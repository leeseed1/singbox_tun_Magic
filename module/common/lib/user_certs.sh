# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

# Android stores user-installed CA certificates ("personal certificates" added
# in Settings > Security > Install a certificate) as PEM files. The exact
# location varies by Android version and ROM:
#   /data/misc/user/<userid>/cacerts-added/   (Android 10+ / KeyStore2)
#   /data/misc/user/<userid>/certs-added/     (some OEM builds)
#   /data/misc/keychain/cacerts-added/        (Android 9 and earlier)
#   /data/misc/keychain/certs-added/          (legacy KeyStore location)
#
# Go -- and therefore sing-box and magic-fetch -- reads the *system* CA store
# (/system/etc/security/cacerts) plus /data/misc/keychain/certs-added by
# default, but NOT the user/*/cacerts-added locations where modern Android
# actually puts them. So TLS to any server that presents a cert signed by one
# of those personal CAs fails with "certificate signed by unknown authority".
#
# This syncs every user CA location into $USER_CERTS_DIR and points Go's
# system pool at the system store, the legacy keychain dirs, and the merged
# dir via SSL_CERT_DIR (crypto/x509 honors it on Linux/Android; when set it
# REPLACES the default directory list, so the default dirs must be listed
# explicitly). Call it right before launching a Go child process.
sync_user_certs() {
  mkdir -p "$USER_CERTS_DIR" 2>/dev/null
  # Drop stale copies first so removed user certs are reflected on next start.
  rm -f "$USER_CERTS_DIR"/user-* 2>/dev/null
  if [ "$SBMAGIC_TRUST_USER_CERTS" != "true" ]; then
    unset SSL_CERT_DIR
    return 0
  fi
  count=0
  for dir in \
    /data/misc/user/*/cacerts-added \
    /data/misc/user/*/certs-added \
    /data/misc/keychain/cacerts-added \
    /data/misc/keychain/certs-added; do
    [ -d "$dir" ] || continue
    for src in "$dir"/*; do
      [ -f "$src" ] || continue
      name="user-${src##*/}"
      cp -f "$src" "$USER_CERTS_DIR/$name" 2>/dev/null && count=$((count + 1))
    done
  done
  # Keep the system store AND the legacy keychain dirs (Go's own defaults)
  # first so public CAs and any certs already in the keychain dirs stay
  # trusted; SSL_CERT_DIR replaces the default list, so omitting them here
  # would silently drop them.
  export SSL_CERT_DIR="/system/etc/security/cacerts:/data/misc/keychain/certs-added:/data/misc/keychain/cacerts-added:$USER_CERTS_DIR"
  if [ "$count" -gt 0 ]; then
    log "synced $count user CA cert(s) to $USER_CERTS_DIR; SSL_CERT_DIR=$SSL_CERT_DIR"
  else
    log "no user CA certs found under /data/misc/user/*/cacerts-added, /data/misc/keychain/{certs,cacerts}-added; install the cert via Settings > Security > Install a certificate (CA) first; SSL_CERT_DIR=$SSL_CERT_DIR"
  fi
  return 0
}
