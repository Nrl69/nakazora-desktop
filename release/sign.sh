#!/bin/bash
# Signs dist/manifest.json with the secret key and checks the result with the public one.
# The key is not in the project: ~/.config/nakazora-release/signing.key (or $NAKAZORA_SIGNING_KEY).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
key=${NAKAZORA_SIGNING_KEY:-$HOME/.config/nakazora-release/signing.key}
openssl pkeyutl -sign -inkey "$key" -rawin -in dist/manifest.json -out dist/manifest.sig
openssl pkeyutl -verify -pubin -inkey share/release.pub -rawin -in dist/manifest.json -sigfile dist/manifest.sig
# the installer carries its own copy of the public key
grep -qF "$(sed -n 2p share/release.pub)" install.sh || { echo "install.sh has another key than share/release.pub" >&2; exit 1; }
