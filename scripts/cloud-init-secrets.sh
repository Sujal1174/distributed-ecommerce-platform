#!/bin/bash
# Generate credentials for a new cloud installation, never overwrite an existing set.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
file=.env.cloud.local
umask 077
if [[ -e "$file" ]]; then
  echo "Existing cloud credentials retained. Do not regenerate against populated volumes."
  exit 0
fi
# Generate every value before creating the file.
entries=()
for name in CLOUD_POSTGRES_PASSWORD CLOUD_MONGO_PASSWORD CLOUD_RABBIT_PASSWORD CLOUD_JWT_SECRET CLOUD_JWT_REFRESH_SECRET CLOUD_INVENTORY_TOKEN CLOUD_GRAFANA_PASSWORD; do
  secret=$(openssl rand -hex 32)
  entries+=("$name=$secret")
done
# Prevent overwriting even if another invocation races this one.
set -C
printf '%s\n' "${entries[@]}" > "$file"
chmod 600 "$file"
echo "Created private cloud credentials (values not displayed)."
