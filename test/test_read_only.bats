#!/usr/bin/env bats

load 'libs/bats-support/load'
load 'libs/bats-assert/load'
load 'helpers.sh'

setup_file() {
    CONTAINER=$(start_container -e FTLCONF_misc_readOnly=true)
    wait_for_log "$CONTAINER" "########## FTL started"
    export CONTAINER
}

teardown_file() {
    docker rm -f "$CONTAINER" > /dev/null 2>&1 || true
}

# ---- Defaults with misc.readOnly = true -------------------------------------

@test "Random password is required in read-only mode" {
    run docker exec "$CONTAINER" curl -s --retry 10 --retry-connrefused -o /dev/null -w '%{http_code}' http://localhost/api/auth
    assert_output "401"

    local password
    password=$(docker logs "$CONTAINER" 2>&1 | sed -n 's/.*assigning random password: //p' | tr -d '\r')
    run docker exec "$CONTAINER" curl -s -o /dev/null -w '%{http_code}' -d "{\"password\":\"${password}\"}" http://localhost/api/auth
    assert_output "200"
}

@test "Default DNS upstreams are used in read-only mode" {
    run docker logs "$CONTAINER"
    assert_output --partial "FTLCONF_dns_upstreams is used"
    run docker exec "$CONTAINER" grep "^server=" /etc/pihole/dnsmasq.conf
    assert_output --partial "8.8.8.8"
    assert_output --partial "8.8.4.4"
}
