#!/usr/bin/env bash

set -euo pipefail

sensitive_key='^(token|bootstraptoken|secret|secretboxencryptionsecret|secretboxEncryptionSecret|id|crt|key|ca|certificate-authority-data|client-certificate-data|client-key-data)$'
failed=0

# Audit every committed SOPS file: the legacy/full configs under config/ and
# the talhelper cluster secret at the repo root.
shopt -s nullglob
for file in config/*.sops.yaml talsecret.sops.yaml; do
    while IFS=$'\t' read -r path value; do
        key="${path##*.}"

        if [[ "$key" =~ $sensitive_key ]] &&
           [[ -n "$value" ]] &&
           [[ "$value" != ENC\[* ]]; then
            printf 'ERROR: plaintext sensitive value at %s in %s\n' "$path" "$file" >&2
            failed=1
        fi
    done < <(
        yq -r \
            '.. | select(tag != "!!map" and tag != "!!seq") |
            [(path | join(".")), .] | @tsv' \
            "$file"
    )
done

if ((failed)); then
    exit 1
fi

echo "All known sensitive fields are encrypted."

