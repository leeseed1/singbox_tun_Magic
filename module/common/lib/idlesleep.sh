# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

IDLESLEEP_CHAIN=SBMAGIC_SLEEP
IDLESLEEP_TUN_GRACE_BYTES=4096

idlesleep_enabled() {
  [ "$SBMAGIC_IDLE_SLEEP" = "true" ] || return 1
  [ "$SBMAGIC_PACKAGE_MODE" = "white" ] || return 1
  return 0
}

idlesleep_alive() {
  pid="$(cat "$IDLESLEEP_PID_FILE" 2>/dev/null)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null
}

idlesleep_state() {
  idlesleep_enabled || { echo disabled; return 0; }
  state="$(cat "$IDLESLEEP_STATE_FILE" 2>/dev/null)"
  [ -n "$state" ] || state=running
  echo "$state"
}

idlesleep_include_signature() {
  idlesleep_file_signature "$INCLUDE_FILE"
  idlesleep_file_signature "$UIDS_INCLUDE_FILE"
}

idlesleep_file_signature() {
  file="$1"
  if [ ! -f "$file" ]; then
    echo "$file:none"
    return 0
  fi
  printf '%s:' "$file"
  cksum "$file" 2>/dev/null || {
    wc -c "$file" 2>/dev/null
    file_mtime_epoch "$file"
  }
}

idlesleep_list_packages() {
  [ -f "$INCLUDE_FILE" ] || return 0
  awk '
    {
      line = $0
      sub(/\r$/, "", line)
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]+$/, "", line)
      if (line != "" && line !~ /^#/) print line
    }
  ' "$INCLUDE_FILE" 2>/dev/null
}

idlesleep_package_listing() {
  if command -v cmd >/dev/null 2>&1; then
    cmd package list packages -U 2>/dev/null && return 0
  fi
  if command -v pm >/dev/null 2>&1; then
    pm list packages -U 2>/dev/null && return 0
  fi
  return 1
}

idlesleep_list_custom_uids() {
  [ -f "$UIDS_INCLUDE_FILE" ] || return 0
  awk '
    {
      line = $0
      sub(/\r$/, "", line)
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]+$/, "", line)
      if (line != "" && line !~ /^#/ && line ~ /^[0-9]+$/ && line + 0 <= 4294967293) print line
    }
  ' "$UIDS_INCLUDE_FILE" 2>/dev/null
}

idlesleep_whitelist_uids() {
  sig="$(idlesleep_include_signature)"
  if [ -f "$IDLESLEEP_UIDS_FILE" ] && [ -f "$IDLESLEEP_UIDS_SIG_FILE" ] && [ "$(cat "$IDLESLEEP_UIDS_SIG_FILE" 2>/dev/null)" = "$sig" ]; then
    cat "$IDLESLEEP_UIDS_FILE" 2>/dev/null
    return 0
  fi
  custom_uids="$(idlesleep_list_custom_uids)"
  pkgs="$(idlesleep_list_packages)"
  if [ -z "$pkgs" ]; then
    printf '%s\n' "$custom_uids" | awk 'NF' | sort -u > "$IDLESLEEP_UIDS_FILE"
    printf '%s\n' "$sig" > "$IDLESLEEP_UIDS_SIG_FILE"
    chmod 600 "$IDLESLEEP_UIDS_FILE" "$IDLESLEEP_UIDS_SIG_FILE" 2>/dev/null || true
    cat "$IDLESLEEP_UIDS_FILE" 2>/dev/null
    return 0
  fi
  tmp_pkgs="$IDLESLEEP_UIDS_FILE.pkgs.$$"
  tmp_listing="$IDLESLEEP_UIDS_FILE.listing.$$"
  tmp_uids="$IDLESLEEP_UIDS_FILE.tmp.$$"
  printf '%s\n' "$pkgs" > "$tmp_pkgs" || return 1
  listing="$(idlesleep_package_listing)" || {
    rm -f "$tmp_pkgs" "$tmp_listing" "$tmp_uids"
    return 1
  }
  printf '%s\n' "$listing" > "$tmp_listing" || {
    rm -f "$tmp_pkgs" "$tmp_listing" "$tmp_uids"
    return 1
  }
  awk '
    FNR == NR {
      if ($0 != "") wanted[$0] = 1
      next
    }
    {
      pkg = $1
      sub(/^package:/, "", pkg)
      if (!wanted[pkg]) next
      for (i = 2; i <= NF; i++) {
        if ($i ~ /^uid:[0-9]+$/) {
          sub(/^uid:/, "", $i)
          print $i
          break
        }
      }
  }
  ' "$tmp_pkgs" "$tmp_listing" > "$tmp_uids.resolved" || {
    rm -f "$tmp_pkgs" "$tmp_listing" "$tmp_uids" "$tmp_uids.resolved"
    return 1
  }
  { cat "$tmp_uids.resolved" 2>/dev/null; printf '%s\n' "$custom_uids"; } | awk 'NF' | sort -u > "$tmp_uids" || {
    rm -f "$tmp_pkgs" "$tmp_listing" "$tmp_uids" "$tmp_uids.resolved"
    return 1
  }
  rm -f "$tmp_uids.resolved"
  rm -f "$tmp_pkgs" "$tmp_listing"
  mv -f "$tmp_uids" "$IDLESLEEP_UIDS_FILE"
  printf '%s\n' "$sig" > "$IDLESLEEP_UIDS_SIG_FILE"
  chmod 600 "$IDLESLEEP_UIDS_FILE" "$IDLESLEEP_UIDS_SIG_FILE" 2>/dev/null || true
  cat "$IDLESLEEP_UIDS_FILE" 2>/dev/null
}

idlesleep_whitelist_active_proc() {
  uids="$1"
  for proc in /proc/[0-9]*; do
    [ -r "$proc/status" ] || continue
    uid="$(sed -n 's/^Uid:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$proc/status" 2>/dev/null | sed -n '1p')"
    case " $uids " in
      *" $uid "*)
        cmdline="$(tr '\000' ' ' < "$proc/cmdline" 2>/dev/null || true)"
        [ -n "$cmdline" ] && return 0
        ;;
    esac
  done
  return 1
}

idlesleep_whitelist_active() {
  uids="$(idlesleep_whitelist_uids 2>/dev/null)"
  [ -n "$uids" ] || return 1
  uid_list="$(printf '%s\n' "$uids" | tr '\n' ' ')"
  if command -v ps >/dev/null 2>&1; then
    tmp_ps="$IDLESLEEP_UIDS_FILE.ps.$$"
    if ps -A -o UID,ARGS > "$tmp_ps" 2>/dev/null; then
      if awk -v uids=" $uid_list " '
        NR == 1 { next }
        index(uids, " " $1 " ") && $2 != "" { found = 1; exit }
        END { exit(found ? 0 : 1) }
      ' "$tmp_ps"; then
        rm -f "$tmp_ps"
        return 0
      fi
      rm -f "$tmp_ps"
      return 1
    else
      rm -f "$tmp_ps"
    fi
  fi
  idlesleep_whitelist_active_proc "$uid_list" && return 0
  return 1
}

remove_idle_sleep_firewall_one() {
  bin="$1"
  command -v "$bin" >/dev/null 2>&1 || return 0
  while iptables_run "$bin" -D OUTPUT -j "$IDLESLEEP_CHAIN"; do :; done
  iptables_run "$bin" -F "$IDLESLEEP_CHAIN" || true
  iptables_run "$bin" -X "$IDLESLEEP_CHAIN" || true
}

remove_idle_sleep_firewall() {
  remove_idle_sleep_firewall_one iptables
  remove_idle_sleep_firewall_one ip6tables
  rm -f "$IDLESLEEP_BLOCK_FILE"
}

apply_idle_sleep_firewall_one() {
  bin="$1"
  uids="$2"
  command -v "$bin" >/dev/null 2>&1 || return 1
  iptables_run "$bin" -N "$IDLESLEEP_CHAIN" || return 1
  iptables_run "$bin" -A "$IDLESLEEP_CHAIN" -o lo -j RETURN || return 1
  for uid in $uids; do
    iptables_run "$bin" -A "$IDLESLEEP_CHAIN" -m owner --uid-owner "$uid" -j REJECT || return 1
  done
  iptables_run "$bin" -I OUTPUT 1 -j "$IDLESLEEP_CHAIN" || return 1
}

apply_idle_sleep_firewall() {
  remove_idle_sleep_firewall
  uids="$(idlesleep_whitelist_uids 2>/dev/null)"
  if [ -z "$uids" ]; then
    if package_file_has_entries "$INCLUDE_FILE"; then
      log "idle sleep block skipped: whitelist UID resolution failed"
      return 1
    fi
    return 0
  fi
  if ! apply_idle_sleep_firewall_one iptables "$uids"; then
    log "idle sleep block failed: iptables owner match unavailable"
    remove_idle_sleep_firewall
    return 1
  fi
  if ! apply_idle_sleep_firewall_one ip6tables "$uids"; then
    log "idle sleep block failed: ip6tables owner match unavailable"
    remove_idle_sleep_firewall
    return 1
  fi
  printf '%s\n' "$uids" > "$IDLESLEEP_BLOCK_FILE"
  chmod 600 "$IDLESLEEP_BLOCK_FILE" 2>/dev/null || true
  log "idle sleep block active for whitelist UIDs: $(printf '%s' "$uids" | tr '\n' ' ')"
}

idlesleep_connection_count() {
  pid_alive || { echo 0; return 0; }
  ensure_api_env || { echo 1; return 0; }
  old_api_max_time="$API_MAX_TIME"
  API_MAX_TIME=2
  out="$(api_call_once GET /connections "" 2>/dev/null)"
  rc=$?
  API_MAX_TIME="$old_api_max_time"
  [ "$rc" -eq 0 ] || { echo 1; return 0; }
  printf '%s' "$out" | grep -o '"id"' | wc -l | tr -d ' '
}

idlesleep_tun_bytes() {
  rx="$(cat "/sys/class/net/$SBMAGIC_INTERFACE/statistics/rx_bytes" 2>/dev/null || echo 0)"
  tx="$(cat "/sys/class/net/$SBMAGIC_INTERFACE/statistics/tx_bytes" 2>/dev/null || echo 0)"
  case "$rx" in ''|*[!0-9]*) rx=0 ;; esac
  case "$tx" in ''|*[!0-9]*) tx=0 ;; esac
  echo $((rx + tx))
}

idlesleep_tun_bytes_changed() {
  old="$1"
  new="$2"
  case "$old" in ''|*[!0-9]*) return 1 ;; esac
  case "$new" in ''|*[!0-9]*) return 1 ;; esac
  if [ "$new" -ge "$old" ]; then
    diff=$((new - old))
  else
    diff=$((old - new))
  fi
  [ "$diff" -gt "$IDLESLEEP_TUN_GRACE_BYTES" ]
}

idlesleep_stop_runtime() {
  echo parked > "$IDLESLEEP_PARK_FILE"
  chmod 600 "$IDLESLEEP_PARK_FILE" 2>/dev/null || true
  acquire_start_lock || {
    rm -f "$IDLESLEEP_PARK_FILE"
    log "idle sleep skipped: service operation busy"
    return 1
  }
  stop_last_good_promote_timer
  stop_netwatch
  stop_service_locked
  restore_tcp_congestion_control
  release_start_lock
  return 0
}

idlesleep_enter_sleep() {
  idlesleep_whitelist_active && return 0
  if [ "$SBMAGIC_IDLE_SLEEP_BLOCK_WHITELIST" = "true" ]; then
    apply_idle_sleep_firewall || return 1
  else
    remove_idle_sleep_firewall
  fi
  echo sleeping > "$IDLESLEEP_STATE_FILE"
  chmod 600 "$IDLESLEEP_STATE_FILE" 2>/dev/null || true
  log "idle sleep stopping core"
  if ! idlesleep_stop_runtime; then
    remove_idle_sleep_firewall
    rm -f "$IDLESLEEP_PARK_FILE"
    echo running > "$IDLESLEEP_STATE_FILE"
    chmod 600 "$IDLESLEEP_STATE_FILE" 2>/dev/null || true
    return 1
  fi
  return 0
}

idlesleep_wake() {
  log "idle sleep waking core"
  rm -f "$IDLESLEEP_PARK_FILE"
  if watchdog_alive && wait_for_service_start; then
    remove_idle_sleep_firewall
    echo running > "$IDLESLEEP_STATE_FILE"
    chmod 600 "$IDLESLEEP_STATE_FILE" 2>/dev/null || true
    log "idle sleep wake complete"
    return 0
  fi
  if start_service >/dev/null 2>>"$CONTROL_LOG"; then
    remove_idle_sleep_firewall
    echo running > "$IDLESLEEP_STATE_FILE"
    chmod 600 "$IDLESLEEP_STATE_FILE" 2>/dev/null || true
    log "idle sleep wake complete"
    return 0
  fi
  log "idle sleep wake failed; whitelist block kept"
  return 1
}

idlesleep() {
  echo $$ > "$IDLESLEEP_PID_FILE"
  chmod 600 "$IDLESLEEP_PID_FILE" 2>/dev/null || true
  trap 'idlesleep_cleanup' EXIT INT TERM HUP
  log "idle sleep monitor started"

  idle_since=0
  last_bytes=""
  while true; do
    if ! load_settings >/dev/null 2>>"$CONTROL_LOG"; then
      log "idle sleep paused: settings invalid"
      sleep 30
      continue
    fi
    if ! idlesleep_enabled; then
      log "idle sleep monitor exiting: disabled or non-white mode"
      remove_idle_sleep_firewall
      rm -f "$IDLESLEEP_STATE_FILE" "$IDLESLEEP_PID_FILE"
      exit 0
    fi

    interval="$SBMAGIC_IDLE_SLEEP_SCAN_INTERVAL"
    case "$interval" in ''|*[!0-9]*) interval=30 ;; esac

    if ! pid_alive; then
      echo sleeping > "$IDLESLEEP_STATE_FILE"
      if [ "$SBMAGIC_IDLE_SLEEP_BLOCK_WHITELIST" = "true" ] && [ ! -f "$IDLESLEEP_BLOCK_FILE" ]; then
        apply_idle_sleep_firewall >/dev/null 2>>"$CONTROL_LOG" || true
      fi
      if idlesleep_whitelist_active; then
        idlesleep_wake >/dev/null 2>>"$CONTROL_LOG" || true
        idle_since=0
      fi
      sleep "$interval"
      continue
    fi

    echo running > "$IDLESLEEP_STATE_FILE"
    remove_idle_sleep_firewall
    if idlesleep_whitelist_active; then
      idle_since=0
      last_bytes="$(idlesleep_tun_bytes)"
      sleep "$interval"
      continue
    fi

    conn_count="$(idlesleep_connection_count)"
    case "$conn_count" in ''|*[!0-9]*) conn_count=1 ;; esac
    current_bytes="$(idlesleep_tun_bytes)"
    if [ "$conn_count" -gt 0 ] || { [ -n "$last_bytes" ] && idlesleep_tun_bytes_changed "$last_bytes" "$current_bytes"; }; then
      idle_since=0
      last_bytes="$current_bytes"
      sleep "$interval"
      continue
    fi

    now="$(current_epoch)"
    [ "$idle_since" -gt 0 ] 2>/dev/null || idle_since="$now"
    last_bytes="$current_bytes"
    if [ "$now" -gt 0 ] && [ $((now - idle_since)) -ge "$SBMAGIC_IDLE_SLEEP_IDLE_SECONDS" ]; then
      idlesleep_enter_sleep >/dev/null 2>>"$CONTROL_LOG" || true
      idle_since=0
    fi
    sleep "$interval"
  done
}

idlesleep_cleanup() {
  if [ "$(cat "$IDLESLEEP_PID_FILE" 2>/dev/null)" = "$$" ]; then
    rm -f "$IDLESLEEP_PID_FILE"
  fi
}

stop_idlesleep() {
  if [ -f "$IDLESLEEP_PID_FILE" ]; then
    pid="$(cat "$IDLESLEEP_PID_FILE" 2>/dev/null)"
    case "$pid" in
      ''|*[!0-9]*) ;;
      *)
        [ "$pid" != "$$" ] && kill "$pid" 2>/dev/null
        sleep 1
        [ "$pid" != "$$" ] && kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
        ;;
    esac
    rm -f "$IDLESLEEP_PID_FILE"
  fi
  if command -v pgrep >/dev/null 2>&1; then
    for pid in $(pgrep -f "$DATA_DIR/magicctl idlesleep" 2>/dev/null); do
      [ "$pid" = "$$" ] && continue
      kill "$pid" 2>/dev/null
      sleep 1
      kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    done
  fi
  remove_idle_sleep_firewall
  rm -f "$IDLESLEEP_STATE_FILE" "$IDLESLEEP_PARK_FILE"
}

sync_idlesleep() {
  if idlesleep_enabled; then
    idlesleep_alive && return 0
    "$0" idlesleep >/dev/null 2>&1 &
    return 0
  fi
  stop_idlesleep
}
