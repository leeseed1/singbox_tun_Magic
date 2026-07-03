# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

speedtest() {
  tag="${1:-proxy}"
  url="${2:-https://www.gstatic.com/generate_204}"
  timeout_ms="${3:-8000}"
  "$RENDERER" speedtest --data-dir "$DATA_DIR" --tag "$tag" --url "$url" --timeout-ms "$timeout_ms"
}
