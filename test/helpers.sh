#!/usr/bin/env bash
# Shared container helper functions for BATS test files

start_container() {
    local platform_args=()
    [ -n "${CIPLATFORM:-}" ] && platform_args=(--platform "${CIPLATFORM}")
    docker run -d -t "${platform_args[@]}" -e TZ="Europe/London" "$@" pihole:test
}

wait_for_log() {
    local container="$1"
    local pattern="$2"
    local timeout=180
    local elapsed=0
    printf "Waiting for '%s' in %.30s... " "${pattern}" "${container}"
    until docker logs "${container}" 2>&1 | grep -q "${pattern}"; do
        sleep 1
        elapsed=$(( elapsed + 1 ))
        if (( elapsed >= timeout )); then
            echo "TIMEOUT"
            echo "--- Container logs ---"
            docker logs "${container}"
            return 1
        fi
    done
    echo "ready (${elapsed}s)"
}

wait_for_dns() {
    local container="$1"
    local elapsed=0
    until docker exec "${container}" dig +short +norecurse +retry=0 +time=1 @127.0.0.1 pi.hole; do
        sleep 1
        elapsed=$(( elapsed + 1 ))
        if (( elapsed >= 30 )); then
            echo "No DNS answer --- Container logs ---"
            docker logs "${container}"
            return 1
        fi
    done
}
