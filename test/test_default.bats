#!/usr/bin/env bats

load 'libs/bats-support/load'
load 'libs/bats-assert/load'
load 'helpers.sh'

setup_file() {
    CONTAINER=$(start_container)
    wait_for_log "$CONTAINER" "########## FTL started"
    export CONTAINER
    # Force tests in this file to run sequentially since the shutdown test will destroy the container that other tests depend on
    export BATS_NO_PARALLELIZE_WITHIN_FILE=true
}

teardown_file() {
    docker rm -f "$CONTAINER" > /dev/null 2>&1 || true
}

# ---- FTL binary -------------------------------------------------------------

@test "FTL reports version" {
    run docker exec "$CONTAINER" pihole-FTL -vv
    assert_success
    assert_output --partial "Version:"
}

@test "FTL reports correct architecture" {
    [ -n "${CIPLATFORM:-}" ] || skip "CIPLATFORM not set, running locally"
    run docker exec "$CONTAINER" pihole-FTL -vv
    assert_success
    assert_output --partial "Architecture:"
    assert_output --partial "$CIPLATFORM"
}

# ---- Container configuration ------------------------------------------------

@test "Cron file is valid" {
    run docker exec "$CONTAINER" /usr/bin/crontab /crontab.txt
    assert_success
}

@test "The gravity cron job does not write through a symlink in /var/log/pihole" {
    docker exec "$CONTAINER" sh -c 'echo canary > /root/canary && chmod 0600 /root/canary'
    docker exec -u pihole "$CONTAINER" ln -sf /root/canary /var/log/pihole/pihole_updateGravity.log
    # Run the installed line as crond does, i.e., as root
    docker exec "$CONTAINER" sh -c 'eval "$(crontab -l | grep updateGravity | sed -E "s/^([^ ]+ +){5}//")"' || true
    run docker exec "$CONTAINER" cat /root/canary
    assert_output "canary"
    docker exec "$CONTAINER" rm -f /root/canary /var/log/pihole/pihole_updateGravity.log
}

@test "The gravity cron job keeps the container environment" {
    # Gravity's downloads need e.g. http_proxy, run printenv in its place
    docker exec -e http_proxy=http://proxy.invalid:3128 "$CONTAINER" sh -c 'eval "$(crontab -l | grep updateGravity | sed -E "s/^([^ ]+ +){5}//; s/pihole updateGravity/printenv http_proxy/")"'
    run docker exec "$CONTAINER" cat /var/log/pihole/pihole_updateGravity.log
    assert_output "http://proxy.invalid:3128"
    docker exec "$CONTAINER" rm -f /var/log/pihole/pihole_updateGravity.log
}

# ---- Web log is tailed to docker log ------------------------------------------------

@test "Web server log is tailed to docker log" {
    run docker logs "$CONTAINER"
    assert_success
    assert_output --partial "Initializing HTTP server on ports"
}

# ---- Web password setup -----------------------------------------------------

@test "Random password is assigned on fresh start" {
    run docker logs "$CONTAINER"
    assert_success
    assert_output --partial "assigning random password:"
}

# ---- Gravity database -------------------------------------------------------

@test "Default adlist is added to the gravity database on a fresh volume" {
    run docker exec "$CONTAINER" sh -c 'pihole-FTL sqlite3 /etc/pihole/gravity.db "SELECT address FROM adlist;"'
    assert_success
    assert_output "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
}

@test "Gravity runs on an existing database only if it was never completed" {
    docker exec "$CONTAINER" pihole-FTL sqlite3 /etc/pihole/gravity.db "DELETE FROM info WHERE property = 'updated';"
    # A failing "timeout" stands for unavailable DNS
    run docker exec "$CONTAINER" bash -c '. /usr/bin/bash_functions.sh; timeout() { return 1; }; migrate_gravity'
    assert_success
    assert_output --partial "Gravity has never been completed and DNS is unavailable"

    run docker exec "$CONTAINER" bash -c '. /usr/bin/bash_functions.sh; migrate_gravity'
    assert_success
    assert_output --partial "Gravity has never been completed on this database"

    run docker exec "$CONTAINER" bash -c '. /usr/bin/bash_functions.sh; migrate_gravity'
    assert_success
    refute_output --partial "Gravity has never been completed on this database"
}

# ---- Container services -----------------------------------------------------

@test "crond is running" {
    run docker exec "$CONTAINER" pgrep crond
    assert_success
}

@test "Logrotate config is installed" {
    run docker exec "$CONTAINER" test -f /etc/logrotate.d/pihole
    assert_success
}

@test "Logrotate is scheduled without --force" {
    run docker exec "$CONTAINER" crontab -l
    assert_success
    assert_output --partial "/usr/sbin/logrotate /etc/logrotate.d/pihole"
    refute_output --partial "logrotate --force"
}

# ---- Default configuration --------------------------------------------------

@test "Default DNS upstreams are applied when none are configured" {
    run docker exec "$CONTAINER" pihole-FTL --config -q dns.upstreams
    assert_success
    assert_output --partial "8.8.8.8"
    assert_output --partial "8.8.4.4"
}

# ---- Web interface ----------------------------------------------------------

@test "Web interface is accessible" {
    run docker exec "$CONTAINER" curl -sf /dev/null http://localhost/admin/
    assert_success
}

# ---- Docker image -----------------------------------------------------------

@test "/pihole.docker.tag is present" {
    run docker exec "$CONTAINER" test -f /pihole.docker.tag
    assert_success
}

@test "git trusts the Core and Web repositories for the pihole user" {
    run docker exec "$CONTAINER" git config --system --get-all safe.directory
    assert_success
    assert_line "/etc/.pihole"
    assert_line "/var/www/html/admin"
}

@test "updatechecker run as root writes local versions as the pihole user" {
    run docker exec "$CONTAINER" pihole updatechecker
    assert_success

    run docker exec "$CONTAINER" stat -c '%a %U' /etc/pihole/versions
    assert_output "644 pihole"

    run docker exec "$CONTAINER" cat /etc/pihole/versions
    assert_line --partial "CORE_VERSION="
    refute_line "CORE_VERSION=null"
    refute_line "WEB_VERSION=null"
}

@test "macvendor.db is present" {
    run docker exec "$CONTAINER" test -f /macvendor.db
    assert_success
}

@test "macvendor.db path is configured in FTL" {
    run docker exec "$CONTAINER" pihole-FTL --config -q files.macvendor
    assert_success
    assert_output "/macvendor.db"
}

# ---- Runtime ----------------------------------------------------------------

@test "FTL is running as the pihole user" {
    run docker exec "$CONTAINER" pgrep -u pihole pihole-FTL
    assert_success
}

@test "Capabilities are applied to pihole-FTL" {
    run docker exec "$CONTAINER" getcap /usr/bin/pihole-FTL
    assert_success
    assert_output --partial "cap_net_raw"
}

@test "Container starts without CAP_DAC_OVERRIDE" {
    # The FTL log is not readable by others, so root cannot follow it without this capability
    local container
    container=$(start_container --cap-drop ALL \
        --cap-add CHOWN --cap-add KILL --cap-add NET_BIND_SERVICE \
        --cap-add SETFCAP --cap-add SETGID --cap-add SETUID)
    run wait_for_log "$container" "########## FTL started"
    assert_success
    # The web server log is followed as well
    run wait_for_log "$container" "Initializing HTTP server on ports"
    assert_success

    # The config has to be readable, otherwise no upstreams are set and every
    # restart tries to assign a new password
    docker restart "$container"
    sleep 20
    run docker exec -u pihole "$container" pihole-FTL --config -q dns.upstreams
    assert_output --partial "8.8.8.8"
    run bash -c "docker logs $container 2>&1 | grep -c 'assigning random password'"
    assert_output "1"

    # Run the installed logrotate line as crond does, i.e., as root
    run docker exec "$container" sh -c 'eval "$(crontab -l | grep logrotate | sed -E "s/^([^ ]+ +){5}//; s/--state/--force --state/")"'
    assert_success
    run docker exec "$container" test -f /var/log/pihole/FTL.log.1
    assert_success

    docker rm -f "$container" > /dev/null
}

@test "The FTL log is followed when FTL runs as root" {
    local container
    container=$(start_container -e DNSMASQ_USER=root)
    run wait_for_log "$container" "########## FTL started"
    docker rm -f "$container" > /dev/null
    assert_success
}

# ---- FTL shutdown (DO THIS LAST!)---------------------------------------------

@test "FTL starts up and shuts down cleanly" {
    # Stop gracefully (SIGTERM), then capture logs before teardown_file removes it
    run docker stop "$CONTAINER"
    local logs
    logs=$(docker logs "$CONTAINER" 2>&1)

    run echo "$logs"
    assert_output --partial "INFO: ########## FTL terminated after"
    assert_output --partial "(code 0)"
}
