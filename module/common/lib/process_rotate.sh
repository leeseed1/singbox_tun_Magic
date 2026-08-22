# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

# Random process-name rotation. When SBMAGIC_PROCESS_NAME_MODE=random, a
# dedicated daemon watches the clock and every SBMAGIC_PROCESS_ROTATE_HOURS
# hours drops the persisted random name (runtime/process-name.random) and
# restarts the service; the next start regenerates a fresh name via
# resolve_process_name(). Works alongside the watchdog: restart_service goes
# through the supervisor restart file, so the watchdog (not this daemon) owns
# the actual stop/start and crash handling.
process_rotate_interval_seconds() {
  hours="${SBMAGIC_PROCESS_ROTATE_HOURS:-24}"
  case "$hours" in ''|*[!0-9]*) hours=24 ;; esac
  [ "$hours" -ge 1 ] && [ "$hours" -le 720 ] || hours=24
  echo $((hours * 3600))
}

process_rotate_alive() {
  [ -f "$PROCESS_ROTATE_PID_FILE" ] || return 1
  rpid="$(cat "$PROCESS_ROTATE_PID_FILE" 2>/dev/null)"
  case "$rpid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$rpid" 2>/dev/null || return 1
  cmdline="$(tr '\000' ' ' < "/proc/$rpid/cmdline" 2>/dev/null)"
  case "$cmdline" in
    *"$DATA_DIR/magicctl"*"rotate"*) return 0 ;;
    *) return 1 ;;
  esac
}

process_rotate_cleanup() {
  if [ "$(cat "$PROCESS_ROTATE_PID_FILE" 2>/dev/null)" = "$$" ]; then
    rm -f "$PROCESS_ROTATE_PID_FILE"
  fi
}

process_rotate() {
  echo $$ > "$PROCESS_ROTATE_PID_FILE"
  trap 'process_rotate_cleanup' EXIT INT TERM HUP
  log "process name rotate daemon started"
  while true; do
    if ! load_settings >/dev/null 2>&1; then
      log "process name rotate paused: settings invalid"
      sleep 60
      continue
    fi
    if [ "$SBMAGIC_PROCESS_NAME_MODE" != "random" ] || [ "$SBMAGIC_ENABLED" != "true" ]; then
      log "process name rotate exiting: mode=$SBMAGIC_PROCESS_NAME_MODE enabled=$SBMAGIC_ENABLED"
      break
    fi
    now="$(current_epoch)"
    last="$(cat "$PROCESS_ROTATE_STATE_FILE" 2>/dev/null)"
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    if [ ! -f "$PROCESS_ROTATE_STATE_FILE" ]; then
      # First tick: record the baseline so the first rotation is not instant.
      if [ "$now" -gt 0 ]; then
        echo "$now" > "$PROCESS_ROTATE_STATE_FILE"
        chmod 600 "$PROCESS_ROTATE_STATE_FILE" 2>/dev/null
        last="$now"
      fi
    fi
    if [ "$now" -gt 0 ] && [ "$last" -gt 0 ] && [ $((now - last)) -ge "$(process_rotate_interval_seconds)" ]; then
      log "process name rotate: regenerating random process name"
      rm -f "$PROCESS_NAME_RANDOM_FILE"
      echo "$now" > "$PROCESS_ROTATE_STATE_FILE"
      chmod 600 "$PROCESS_ROTATE_STATE_FILE" 2>/dev/null
      restart_service >/dev/null 2>&1 || true
      continue
    fi
    sleep 60
  done
  return 0
}

stop_process_rotate() {
  killed=""
  if [ -f "$PROCESS_ROTATE_PID_FILE" ]; then
    rpid="$(cat "$PROCESS_ROTATE_PID_FILE" 2>/dev/null)"
    case "$rpid" in
      ''|*[!0-9]*) ;;
      *)
        if [ "$rpid" != "$$" ]; then
          kill "$rpid" 2>/dev/null
          i=0
          while kill -0 "$rpid" 2>/dev/null && [ "$i" -lt 3 ]; do
            sleep 1
            i=$((i + 1))
          done
          kill -0 "$rpid" 2>/dev/null && kill -9 "$rpid" 2>/dev/null
          killed="$killed $rpid"
        fi
        ;;
    esac
    rm -f "$PROCESS_ROTATE_PID_FILE"
  fi
  if command -v pgrep >/dev/null 2>&1; then
    for rpid in $(pgrep -f "$DATA_DIR/magicctl rotate" 2>/dev/null); do
      [ "$rpid" = "$$" ] && continue
      case " $killed " in *" $rpid "*) continue ;; esac
      kill "$rpid" 2>/dev/null
      sleep 1
      kill -0 "$rpid" 2>/dev/null && kill -9 "$rpid" 2>/dev/null
    done
  fi
  rm -f "$PROCESS_ROTATE_PID_FILE"
}

sync_process_rotate() {
  if [ "$SBMAGIC_PROCESS_NAME_MODE" = "random" ] && [ "$SBMAGIC_ENABLED" = "true" ]; then
    process_rotate_alive && return 0
    rm -f "$PROCESS_ROTATE_PID_FILE"
    "$0" rotate >/dev/null 2>&1 &
    return 0
  fi
  stop_process_rotate
}
