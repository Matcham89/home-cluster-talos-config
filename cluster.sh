#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-kubegit}"
ENDPOINT="${ENDPOINT:-https://192.168.1.180:6443}"
TALOS_VERSION="${TALOS_VERSION:-v1.15.0}"
CONFIG_SCHEMA_VERSION="${CONFIG_SCHEMA_VERSION:-v1.13}"
K8S_VERSION="${K8S_VERSION:-1.38.0}"
SCHEMATIC_ID="${SCHEMATIC_ID:-e6d8e3e3098b55a821befb71e64a987523c3b5361690595de245b0efb17df244}"
INSTALL_IMAGE="${INSTALL_IMAGE:-factory.talos.dev/metal-installer/${SCHEMATIC_ID}:${TALOS_VERSION}}"

OP_VAULT="${OP_VAULT:-Talos-Admin}"
OP_TALOSCONFIG_DOC="${OP_TALOSCONFIG_DOC:-kubegit-talosconfig}"
OP_SECRETS_DOC="${OP_SECRETS_DOC:-kubegit-secrets.yaml}"

SECRETS_FILE="${SECRETS_FILE:-}"
RENDERED_DIR="${RENDERED_DIR:-rendered}"
NODES=(control-01 control-02 control-03)

usage() {
  cat <<EOF
Usage: ./cluster.sh <command>

Commands:
  connect    Restore ~/.talos/config from 1Password, pull kubeconfig, and verify nodes
  render     Render rendered/control-0{1,2,3}.yaml using secrets from 1Password
  validate   Validate rendered node configs with talosctl
  check      Verify zero secret files or private keys are tracked in Git
  clean      Remove generated rendered/ configs

Environment overrides:
  OP_VAULT=Talos-Admin   1Password vault name
  SECRETS_FILE=...       Use a local secrets.yaml instead of fetching via op
EOF
}

cmd_connect() {
  umask 077
  mkdir -p "$HOME/.talos"
  op document get "$OP_TALOSCONFIG_DOC" \
    --vault "$OP_VAULT" \
    --out-file "$HOME/.talos/config" \
    --force
  talosctl -e 192.168.1.180 -n 192.168.1.181,192.168.1.182,192.168.1.183 version
  talosctl kubeconfig --nodes 192.168.1.181 --force
  kubectl get nodes -o wide
}

cmd_render() {
  umask 077
  local secrets_path
  TMPDIR_WORK="$(mktemp -d)"
  trap 'rm -rf "${TMPDIR_WORK:-}"' EXIT

  if [[ -n "$SECRETS_FILE" ]]; then
    secrets_path="$SECRETS_FILE"
  elif [[ -f secrets.yaml ]]; then
    secrets_path="secrets.yaml"
  else
    secrets_path="$TMPDIR_WORK/secrets.yaml"
    op document get "$OP_SECRETS_DOC" \
      --vault "$OP_VAULT" \
      --out-file "$secrets_path" \
      --force
  fi

  talosctl gen config "$CLUSTER_NAME" "$ENDPOINT" \
    --with-secrets "$secrets_path" \
    --talos-version "$CONFIG_SCHEMA_VERSION" \
    --kubernetes-version "$K8S_VERSION" \
    --install-image "$INSTALL_IMAGE" \
    --with-docs=false \
    --with-examples=false \
    --output "$TMPDIR_WORK" \
    --force

  # Drop trailing HostnameConfig document so patches/control-0*.yaml set static hostnames cleanly.
  awk '/^---$/{exit} {print}' "$TMPDIR_WORK/controlplane.yaml" > "$TMPDIR_WORK/base.yaml"

  mkdir -p "$RENDERED_DIR"
  for node in "${NODES[@]}"; do
    talosctl machineconfig patch "$TMPDIR_WORK/base.yaml" \
      --patch '[{"op":"remove","path":"/machine/install/disk"},{"op":"remove","path":"/machine/nodeLabels"}]' \
      --patch @patches/common.yaml \
      --patch "@patches/${node}.yaml" \
      -o "${RENDERED_DIR}/${node}.yaml"
    chmod 600 "${RENDERED_DIR}/${node}.yaml"
  done

  echo "Rendered configs in ${RENDERED_DIR}/ (gitignored)."
}

cmd_validate() {
  for node in "${NODES[@]}"; do
    talosctl validate --config "${RENDERED_DIR}/${node}.yaml" --mode metal
  done
}

cmd_check() {
  local fail=0 bad_files file

  bad_files="$(git ls-files | grep -E '(^|/)(secrets\.yaml|talosconfig|kubeconfig|.*\.kubeconfig|controlplane\.yaml|worker\.yaml|talsecret\.ya?ml|.*\.sops\.yaml|keys\.txt|.*\.agekey|rendered/|backup-)' || true)"
  if [[ -n "$bad_files" ]]; then
    echo "FAIL: secret or generated file tracked in Git:"
    echo "$bad_files"
    fail=1
  fi

  while IFS= read -r file; do
    [[ "$file" == "cluster.sh" ]] && continue
    [[ -f "$file" ]] || continue
    if grep -En '(BEGIN [A-Z0-9 ]*PRIVATE KEY|BEGIN CERTIFICATE|secretboxEncryptionSecret|client-key-data|certificate-authority-data|AGE-SECRET-KEY-)' "$file"; then
      echo "FAIL: possible secret material found in $file"
      fail=1
    fi
  done < <(git ls-files)

  [[ "$fail" -eq 0 ]] || exit 1
  echo "OK: zero secret files or credential markers tracked in Git."
}

cmd_clean() {
  rm -rf "$RENDERED_DIR" controlplane.yaml worker.yaml
}

case "${1:-}" in
  connect)  cmd_connect ;;
  render)   cmd_render ;;
  validate) cmd_validate ;;
  check)    cmd_check ;;
  clean)    cmd_clean ;;
  -h|--help|"") usage ;;
  *) echo "Unknown command: $1" >&2; usage >&2; exit 1 ;;
esac
