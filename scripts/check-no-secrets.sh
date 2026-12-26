#!/usr/bin/env bash
set -euo pipefail

# Verify that no secret files or plaintext credentials are tracked or staged in Git.

fail=0

# 1. Check tracked/staged filenames against secret patterns.
bad_files=$(git ls-files | grep -E '(^|/)(secrets\.yaml|talosconfig|kubeconfig|.*\.kubeconfig|controlplane\.yaml|worker\.yaml|talsecret\.ya?ml|.*\.sops\.yaml|keys\.txt|.*\.agekey|rendered/|backup-)' || true)
if [[ -n "$bad_files" ]]; then
  echo "FAIL: secret or generated file tracked in Git:"
  echo "$bad_files"
  fail=1
fi

# 2. Scan tracked file contents for private keys, certs, or cluster secrets.
while IFS= read -r file; do
  [[ "$file" == "scripts/check-no-secrets.sh" ]] && continue
  [[ -f "$file" ]] || continue
  if grep -En '(BEGIN [A-Z0-9 ]*PRIVATE KEY|BEGIN CERTIFICATE|secretboxEncryptionSecret|client-key-data|certificate-authority-data|AGE-SECRET-KEY-)' "$file"; then
    echo "FAIL: possible secret material found in $file"
    fail=1
  fi
done < <(git ls-files)

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi

echo "OK: zero secret files or credential markers tracked in Git."
