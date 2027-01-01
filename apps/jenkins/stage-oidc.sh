#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$JENKINS_HOME"

if [[ ! -e .arbor-oidc-state && ! -L .arbor-oidc-state ]]; then
  if [[ -e config.xml || -L config.xml ]]; then
    echo "Review the existing Jenkins configuration before enabling Authentik." >&2
    exit 1
  fi
  printf 'pending\n' > .arbor-oidc-state
fi
[[ -f .arbor-oidc-state && ! -L .arbor-oidc-state ]]
if [[ ! -e config.xml && ! -L config.xml ]]; then
  grep -qx pending .arbor-oidc-state
  install -m 0600 "$1" config.xml
fi
[[ -f config.xml && ! -L config.xml ]]

# Keep the JDK trust roots and add only Arbor's public CA.
install -m 0600 "$2/lib/openjdk/lib/security/cacerts" "$RUNTIME_DIRECTORY/arbor-cacerts"
"$2/bin/keytool" -importcert -noprompt -alias arbor   -keystore "$RUNTIME_DIRECTORY/arbor-cacerts" -storepass changeit   -file "$CREDENTIALS_DIRECTORY/arbor-ca" >/dev/null
