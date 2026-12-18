#!/bin/sh
# Stores The Agora's free-credits secrets in Cloudflare without printing them.
# Run it yourself in a terminal; never paste these values into chat, GitHub or the app.
#
#   sh scripts/set-secrets.sh openrouter
#       Prompts for The Agora's OpenRouter management key (input hidden)
#       and creates a random salt for hashing network addresses.
#
#   sh scripts/set-secrets.sh devicecheck ~/Downloads/AuthKey_ABC123DEFG.p8
#       Stores the Apple DeviceCheck key ID and private key from the .p8 file.
set -eu
cd "$(dirname "$0")/.."

case "${1:-}" in
  openrouter)
    echo "Paste The Agora's OpenRouter MANAGEMENT key when asked (it will not be shown)."
    wrangler secret put OPENROUTER_MANAGEMENT_KEY
    openssl rand -hex 32 | wrangler secret put IP_HASH_SALT
    ;;
  devicecheck)
    key_file="${2:?Give the path to the AuthKey_<id>.p8 file}"
    key_id=$(basename "$key_file" .p8 | sed 's/^AuthKey_//')
    printf %s "$key_id" | wrangler secret put DEVICECHECK_KEY_ID
    wrangler secret put DEVICECHECK_PRIVATE_KEY < "$key_file"
    echo "DeviceCheck key $key_id stored."
    ;;
  *)
    echo "Usage: sh scripts/set-secrets.sh openrouter | devicecheck <AuthKey_ID.p8>" >&2
    exit 64
    ;;
esac
