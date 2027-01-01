#!/usr/bin/env bats

load 'libs/bats-support/load'
load 'libs/bats-assert/load'
load 'helpers.sh'

teardown() {
    docker rm -f "$CONTAINER" > /dev/null 2>&1 || true
}

# ---- DHCP without NET_ADMIN -------------------------------------------------

@test "DNS works without NET_ADMIN when DHCP is enabled in the environment" {
    CONTAINER=$(start_container \
        -e FTLCONF_dhcp_active=true \
        -e FTLCONF_dhcp_start=10.99.0.10 \
        -e FTLCONF_dhcp_end=10.99.0.20 \
        -e FTLCONF_dhcp_router=10.99.0.1)
    wait_for_log "$CONTAINER" "########## FTL started"
    run docker logs "$CONTAINER"
    assert_output --partial "DHCP will not be started"
    wait_for_dns "$CONTAINER"
}

@test "DNS works without NET_ADMIN when DHCP is enabled in the config file" {
    CONTAINER=$(start_container)
    wait_for_log "$CONTAINER" "########## FTL started"
    docker exec "$CONTAINER" pihole-FTL --config dhcp.start 10.99.0.10
    docker exec "$CONTAINER" pihole-FTL --config dhcp.end 10.99.0.20
    docker exec "$CONTAINER" pihole-FTL --config dhcp.router 10.99.0.1
    docker exec "$CONTAINER" pihole-FTL --config dhcp.active true
    docker restart "$CONTAINER"
    wait_for_log "$CONTAINER" "DHCP will not be started"
    wait_for_dns "$CONTAINER"
}
