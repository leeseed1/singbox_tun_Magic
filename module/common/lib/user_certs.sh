# shellcheck shell=sh
# Loaded by magicctl. Do not execute directly.

# Android stores user-installed CA certificates ("personal certificates" added
# in Settings > Security > Install a certificate) under
# /data/misc/user/<id>/cacerts-added/ as PEM files. Go -- and therefore
# sing-box and magic-fetch -- only reads the *system* CA store by default, so
# TLS to any server that presents a cert signed by one of those personal CAs
# fails with "certificate signed by unknown authority". This syncs the user
# CAs into $USER_CERTS_DIR and points Go's system pool at both the system
# store and the merged dir via SSL_CERT_DIR, which crypto/x509 honors on
# Linux/Android. Call it right before launching a Go child process.
sync_user_certs() {
  mkdir -p "$USER_CERTS_DIR" 2>/dev/null
  # Drop stale copies first so removed user certs are reflected on next start.
  rm -f "$USER_CERTS_DIR"/user-* 2>/dev/null
  if [ "$SBMAGIC_TRUST_USER_CERTS" != "true" ]; then
    unset SSL_CERT_DIR
    return 0
  fi
  count=0
  for dir in /data/misc/user/*/cacerts-added; do
    [ -d "$dir" ] || continue
    for src in "$dir"/*; do
      [ -f "$src" ] || continue
      name="user-${src##*/}"
      [ -e "$USER_CERTS_DIR/$name" ] && continue
      cp -f "$src" "$USER_CERTS_DIR/$name" 2>/dev/null && count=$((count + 1))
    done
  done
  # Go loads every directory listed in SSL_CERT_DIR; keep the system store
  # first so public CAs stay trusted even when no user cert is installed.
  export SSL_CERT_DIR="/system/etc/security/cacerts:$USER_CERTS_DIR"
  [ "$count" -gt 0 ] && log "synced $count user CA cert(s); SSL_CERT_DIR=$SSL_CERT_DIR"
  return 0
}
