#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
WORK_DIR="${TMPDIR:-/tmp}/netwatch-ipv6-events.$$"
mkdir -p "$WORK_DIR"
trap 'rm -rf "$WORK_DIR"' EXIT INT TERM HUP

NETWATCH_IPV6_ADDR_STATE_FILE="$WORK_DIR/ipv6-addrs"
SBMAGIC_INTERFACE=utun0
NETWATCH_LIB_FILE="${NETWATCH_LIB_FILE:-$SCRIPT_DIR/../module/common/lib/netwatch.sh}"

. "$NETWATCH_LIB_FILE"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_success() {
  name="$1"
  shift
  "$@" || fail "$name"
}

assert_failure() {
  name="$1"
  shift
  if "$@"; then
    fail "$name"
  fi
}

cat > "$NETWATCH_IPV6_ADDR_STATE_FILE" <<EOF
wlan0 2408:1111::1/64
EOF

known_refresh='24: wlan0    inet6 2408:1111::1/64 scope global dynamic mngtmpaddr \       valid_lft 3600sec preferred_lft 1800sec'
new_address='24: wlan0    inet6 2408:2222::1/64 scope global dynamic mngtmpaddr \       valid_lft 3600sec preferred_lft 1800sec'
deleted_address='Deleted 24: wlan0    inet6 2408:1111::1/64 scope global dynamic mngtmpaddr \       valid_lft 0sec preferred_lft 0sec'
deprecated_address='24: wlan0    inet6 2408:1111::1/64 scope global deprecated dynamic mngtmpaddr \       valid_lft 3600sec preferred_lft 0sec'
lifetime_only='       valid_lft 3600sec preferred_lft 1800sec'
default_route='default via fe80::1 dev wlan0 table wlan0 proto ra metric 1024'

assert_success "known IPv6 address lifetime refresh should be recognized" netwatch_event_is_known_ipv6_addr_refresh "$known_refresh"
assert_failure "known IPv6 address line should not be treated as a continuation-only lifetime line" netwatch_event_is_ipv6_lifetime_line "$known_refresh"
assert_failure "new IPv6 address should not be treated as a lifetime-only line" netwatch_event_is_ipv6_lifetime_line "$new_address"
assert_success "new IPv6 address should bypass recovery cooldown" netwatch_event_bypasses_cooldown "$new_address"
assert_failure "deleted IPv6 address should not be treated as known refresh" netwatch_event_is_known_ipv6_addr_refresh "$deleted_address"
assert_success "deleted IPv6 address should bypass recovery cooldown" netwatch_event_bypasses_cooldown "$deleted_address"
assert_failure "deprecated IPv6 address should not be treated as a harmless refresh" netwatch_event_is_known_ipv6_addr_refresh "$deprecated_address"
assert_success "deprecated IPv6 address should bypass recovery cooldown" netwatch_event_bypasses_cooldown "$deprecated_address"
assert_success "continuation-only IPv6 lifetime lines should still be ignored" netwatch_event_is_ipv6_lifetime_line "$lifetime_only"
assert_success "default route changes should bypass recovery cooldown" netwatch_event_bypasses_cooldown "$default_route"

echo "ok"
