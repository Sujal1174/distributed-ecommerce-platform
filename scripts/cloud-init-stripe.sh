#!/bin/bash
# Dedicated EC2 sandbox credentials, entered only through stdin or hidden prompts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [[ ! -f .env.cloud.local ]]; then
  echo "Cloud configuration is missing." >&2
  exit 1
fi
# Do not silently replace credentials while existing sandbox orders may be pending.
file=.env.stripe.local
if [[ -e "$file" ]]; then
  echo "Existing Stripe credentials retained. Reconcile pending orders before rotating." >&2
  exit 1
fi
IFS= read -r -s -p 'Stripe sandbox secret key (sk_test_...): ' key
printf '\n'
IFS= read -r -s -p 'Stripe CLI signing secret (whsec_...): ' signing
printf '\n'
if [[ ! "$key" =~ ^sk_test_[A-Za-z0-9]+$ || "$key" == *placeholder* ||
      ! "$signing" =~ ^whsec_[A-Za-z0-9]+$ || "$signing" == *placeholder* ]]; then
  echo "Invalid sandbox credential format; neither value stored." >&2
  exit 1
fi
umask 077
set -C
printf 'CLOUD_STRIPE_SECRET_KEY=%s\nCLOUD_STRIPE_WEBHOOK_SECRET=%s\n' "$key" "$signing" > "$file"
chmod 600 "$file"
unset key signing
echo "Sandbox credentials stored privately. Values not displayed."
