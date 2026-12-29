#!/usr/bin/env sh
# Companion to README.md, "Sample routes and a quick demonstration":
# ../README.md#sample-routes-and-a-quick-demonstration
# Start a fresh server with: ./gradlew run --args='config/demo.properties'
# Run this script promptly after Listening so all requests share one 10-second
# window. The counts below assume no other requests use the demo keys.
set -eu

usage() {
    printf 'Usage: %s [base-url]\n' "$0"
    printf 'Default: http://127.0.0.1:8080\n'
    printf 'Start a fresh demo server, then run this script promptly after Listening.\n'
}

fail() {
    printf '\nFAIL: %s\n' "$1" >&2
    printf 'Use config/demo.properties, restart the server, and rerun promptly without other demo-key traffic.\n' >&2
    exit 1
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 2
fi
case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

DEMO_BASE_URL=${1:-http://127.0.0.1:8080}
DEMO_BASE_URL=${DEMO_BASE_URL%/}
case "$DEMO_BASE_URL" in
    http://*|https://*) ;;
    *) printf 'Base URL must start with http:// or https://.\n' >&2; exit 2 ;;
esac

for demo_tool in curl awk mktemp; do
    command -v "$demo_tool" >/dev/null 2>&1 || fail "Required command not found: $demo_tool"
done
DEMO_TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/rate-limiter-demo.XXXXXX")
trap 'rm -rf "$DEMO_TMP_DIR"' 0
trap 'exit 1' HUP INT TERM

# Execute the README's curl requests, display the real response, and check it.
# Arguments: label, method, path, API key, expected status, optional denial scope.
request() {
    request_label=$1
    request_method=$2
    request_path=$3
    request_key=$4
    request_expected=$5
    request_scope=${6:-}

    printf '\n=== %s ===\n' "$request_label"
    printf '$ curl -i -X %s -H '\''X-API-Key: %s'\'' '\''%s%s'\''\n' \
        "$request_method" "$request_key" "$DEMO_BASE_URL" "$request_path"

    # Do not use --fail: 429 is an expected response. Do not retry writes.
    if ! request_status=$(curl --disable --silent --show-error --connect-timeout 2 --max-time 3 \
        --request "$request_method" --header "X-API-Key: $request_key" \
        --dump-header "$DEMO_TMP_DIR/headers" --output "$DEMO_TMP_DIR/body" \
        --write-out '%{http_code}' "$DEMO_BASE_URL$request_path"); then
        fail "curl could not complete $request_method $request_path."
    fi
    cat "$DEMO_TMP_DIR/headers" "$DEMO_TMP_DIR/body"
    printf '\n'

    [ "$request_status" = "$request_expected" ] || \
        fail "$request_method $request_path expected HTTP $request_expected, received $request_status."

    # README, "Quota semantics and error responses": a 429 identifies the
    # exhausted quota and supplies a positive Retry-After until the next window.
    if [ -n "$request_scope" ]; then
        request_actual_scope=$(awk 'tolower($1) == "x-ratelimit-violations:" { sub(/\r$/, "", $2); print $2 }' "$DEMO_TMP_DIR/headers")
        [ "$request_actual_scope" = "$request_scope" ] || \
            fail "Expected violation scope $request_scope, received $request_actual_scope."
        request_retry=$(awk 'tolower($1) == "retry-after:" { sub(/\r$/, "", $2); print $2 }' "$DEMO_TMP_DIR/headers")
        case "$request_retry" in
            ''|*[!0-9]*) fail 'Retry-After must be a positive whole number of seconds.' ;;
        esac
        [ "$request_retry" -gt 0 ] || fail 'Retry-After must be greater than zero.'
        printf 'PASS: HTTP %s, scope=%s, Retry-After=%ss\n' \
            "$request_status" "$request_actual_scope" "$request_retry"
    else
        printf 'PASS: HTTP %s\n' "$request_status"
    fi
}

printf 'Live rate-limiter demo against %s\n' "$DEMO_BASE_URL"
# README route table: /health is public and unmetered; this readiness check
# leaves both organizations' business quotas untouched.
request 'Health check (unmetered)' GET /health demo-standard 200

# README's first curl loop: standard allows 2 POST /items calls per window.
# Two 201s consume 2 of the org's 5 total requests. The third POST returns
# endpoint 429 and consumes neither quota, leaving the org total at 2.
request 'Standard write 1: admitted' POST /items demo-standard 201
request 'Standard write 2: admitted' POST /items demo-standard 201
request 'Standard write 3: endpoint quota exhausted' POST /items demo-standard 429 endpoint

# README's second curl loop: 3 GETs use the remaining org allowance (2 -> 5).
# The fourth GET returns org 429. Only 3 of this read endpoint's 5 requests
# were admitted, so the exhausted scope is org, not endpoint.
request 'Standard read 1: rejected write did not consume total quota' GET /items demo-standard 200
request 'Standard read 2: admitted' GET /items demo-standard 200
request 'Standard read 3: fifth admitted request overall' GET /items demo-standard 200
request 'Standard read 4: organization quota exhausted' GET /items demo-standard 429 org

# README's "Another org remains independent" request: demo-premium maps to
# globex, whose counters are independent of the exhausted standard org, acme.
request 'Premium read: another organization remains independent' GET /items demo-premium 200
# README's example item route: /items/123 maps to PUT /items/{id}.
# This consumes 1 of premium's 4 PUT requests and its second total request
# out of 10, so it still returns 200 after the premium GET above.
request 'Premium update: item route works' PUT /items/123 demo-premium 200

printf '\nVerified HTTP sequences:\n'
printf '  Standard POST: 201 -> 201 -> 429 (endpoint)\n'
printf '  Standard GET:  200 -> 200 -> 200 -> 429 (org)\n'
printf '  Premium GET and PUT: 200, 200\n'
printf 'PASS: all demo requests matched the README scenario.\n'
