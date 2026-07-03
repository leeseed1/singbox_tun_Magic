# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

speedtest() {
  tag="${1:-proxy}"
  url="${2:-https://www.gstatic.com/generate_204}"
  timeout_ms="${3:-8000}"
  # Follow the configured local (direct) DNS server for the helper's own
  # tcping hostname resolution; see fetcher_run in rulesets.sh.
  [ -n "${SBMAGIC_DNS_LOCAL_SERVER:-}" ] || load_settings_values
  SBMAGIC_DNS_LOCAL_SERVER="${SBMAGIC_DNS_LOCAL_SERVER:-}" \
    "$RENDERER" speedtest --data-dir "$DATA_DIR" --tag "$tag" --url "$url" --timeout-ms "$timeout_ms"
}

