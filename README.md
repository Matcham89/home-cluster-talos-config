# Home Cluster Talos Configuration

Declarative [Talos Linux](https://www.talos.dev/) configuration for the
`talos-homelab` cluster, managed with
[talhelper](https://github.com/budimanjojo/talhelper). One `talconfig.yaml`
defines the cluster plus all six nodes; secrets are stored encrypted with
[SOPS](https://github.com/getsops/sops) and
[age](https://github.com/FiloSottile/age). Git is the source of truth.

## Cluster facts

| Node | Role | IP | hostname | install disk |
|---|---|---|---|---|
| control-01 | controlplane | 192.168.1.181 | control-01 | `/dev/sda` |
| control-02 | controlplane | 192.168.1.182 | control-02 | `/dev/nvme0n1` |
| control-03 | controlplane | 192.168.1.183 | control-03 | `/dev/nvme0n1` |
| worker-01 | worker | 192.168.1.191 | worker-01 | `/dev/sda` |
| worker-02 | worker | 192.168.1.192 | worker-02 | `/dev/sda` |
| worker-03 | worker | 192.168.1.193 | worker-03 | `/dev/sda` |

- Talos **v1.12.2**, kubelet **v1.35.0**. Installer image pinned to the value
  recorded live (`ghcr.io/siderolabs/installer:v1.11.5`).
- Cluster endpoint / control-plane VIP: `https://192.168.1.180:6443`.
- **All `talosctl` commands MUST use `-e 192.168.1.180`.** The per-node
  endpoints `.181`–`.183` are not reachable from the admin laptop; only the
  VIP (`.180`) works.

> [!WARNING]
> **The old full machine configs under `config/` are deprecated and DANGEROUS
> to apply.** `config/controlplane.sops.yaml` is a stale single-node snapshot
> of **control-03** and `config/worker.sops.yaml` is a stale snapshot of
> **worker-03** (older kubelet, single hostname/IP). Applying either with
> `talosctl apply-config` would rename the target node, change its IP, and
> downgrade kubelet. **Never apply them.** They are retained only for the
> cluster secrets/talosconfig they contain (see "Secrets" below) and as
> historical reference. The source of truth is `talconfig.yaml` →
> `talhelper genconfig`.

## Repository layout

```
talconfig.yaml          # Declarative cluster + all 6 nodes (source of truth)
talsecret.sops.yaml     # SOPS-encrypted cluster secrets/PKI (reused, never regenerated)
patches/
  all.yaml              # Config applied to every node (features, discovery, kubelet, install image)
  controlplane.yaml     # Control-plane-only apiServer settings
  worker.yaml           # Worker-only sysctls (incl. user.max_user_namespaces)
clusterconfig/          # talhelper genconfig output (gitignored; plaintext, contains secrets)
ref/                    # Live machine-config captures used as dry-run reference (gitignored)
config/                 # DEPRECATED legacy full configs + talosconfig/kubeconfig (SOPS)
scripts/audit-encryption.sh
Makefile
```

## Prerequisites

```bash
brew install age sops yq talosctl kubectl
# talhelper is not on the budimanjojo brew tap anymore; install the release binary:
#   https://github.com/budimanjojo/talhelper/releases  (or `i.jpillora.com/budimanjojo/talhelper!`)
talhelper --version   # tested with v3.1.11
```

Restore the age identity into `~/.config/sops/age/keys.txt` (from your password
manager) and export it:

```bash
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
age-keygen -y ~/.config/sops/age/keys.txt   # must match the recipient in .sops.yaml
```

Get a working `talosconfig` and `kubeconfig`:

```bash
make decrypt
export TALOSCONFIG="$PWD/.decrypted/talosconfig.yaml"
export KUBECONFIG="$PWD/.decrypted/kubeconfig.yaml"
talosctl -e 192.168.1.180 -n 192.168.1.180 health
kubectl get nodes
```

`make clean` removes the plaintext working copies when you are done.

## Workflow: genconfig → verify → apply

This is the only supported way to change node configuration. **Never skip the
dry-run.**

### 1. Edit the declarative config

Change `talconfig.yaml` or a file under `patches/`, then validate and render:

```bash
make validate          # talhelper validate talconfig talconfig.yaml
make genconfig         # talhelper genconfig -> ./clusterconfig/ (gitignored)
```

`talhelper` reads `talsecret.sops.yaml` directly (SOPS handled transparently),
so the existing cluster PKI/secrets are reused — never regenerated.

### 2. Verify with a dry-run against the live cluster (the gate)

For **each** node, diff the generated config against what is live. Always use
`-e 192.168.1.180`:

```bash
export TALOSCONFIG="$PWD/.decrypted/talosconfig.yaml"
for n in control-01:181 control-02:182 control-03:183 \
         worker-01:191 worker-02:192 worker-03:193; do
  name="${n%%:*}"; ip="192.168.1.${n##*:}"
  echo "### $name ($ip)"
  talosctl apply-config -e 192.168.1.180 -n "$ip" \
    --file "clusterconfig/talos-homelab-$name.yaml" --dry-run
done
```

The diff MUST show **only the change you intended** — no hostname, IP, install
disk, or version regressions. (talhelper renders the network section in the
modern Talos multi-document format — `HostnameConfig` / `LinkConfig` /
`ResolverConfig` / `Layer2VIPConfig` — so the diff will show the legacy
`machine.network` block being replaced by those documents with identical
values. That is a representation migration, not a regression.) If you see any
unexpected content delta, **stop** and fix `talconfig.yaml`/patches before
applying.

### 3. Apply (only after a clean dry-run)

Apply one node at a time, then verify health before moving on.

- `machine.sysctls` changes apply **without a reboot** — use `--mode=no-reboot`
  (or a targeted `talosctl patch mc`).
- Anything touching `install`, disks, or that the dry-run flags as
  "with a reboot" should be applied with care and on a maintenance window.

```bash
# sysctl-only change, no reboot:
talosctl apply-config -e 192.168.1.180 -n 192.168.1.191 \
  --file clusterconfig/talos-homelab-worker-01.yaml --mode=no-reboot

# verify before continuing to the next node:
talosctl -e 192.168.1.180 -n 192.168.1.180 health
kubectl get nodes
```

To apply across nodes, `talhelper gencommand apply` / `talhelper gencommand
upgrade` print the exact per-node commands — but still review each dry-run
first, and add `--mode=no-reboot` for sysctl-only changes.

## Secrets

- `talsecret.sops.yaml` holds the cluster PKI, bootstrap/trustd tokens, cluster
  id/secret, and the secretbox encryption secret. These were imported from the
  existing live cluster (via `talhelper gensecret --from-configfile`), so the
  running cluster's PKI is **reused, never regenerated** — regenerating it would
  break the cluster.
- `config/talosconfig.sops.yaml` is the admin client config (endpoint corrected
  to `192.168.1.180`). `config/kubeconfig.sops.yaml` is the admin kubeconfig.
- The private age identity lives at `~/.config/sops/age/keys.txt` and is never
  committed. Back it up; anyone with it can recover all cluster credentials.

Before every push:

```bash
git status
make verify   # audits that all sensitive fields are ciphertext, then test-decrypts every SOPS file
```

`make verify` covers `config/*.sops.yaml` and `talsecret.sops.yaml`.

## Add / revoke an age recipient (per-laptop keys)

Using a separate key per laptop lets one lost device be revoked without
rotating every other device's key.

1. Generate `~/.config/sops/age/keys.txt` on the new laptop.
2. Run `age-keygen -y ~/.config/sops/age/keys.txt` there to get its `age1...`
   recipient.
3. Add that recipient to the `age` value in `.sops.yaml` (both creation rules).
4. On a machine that can already decrypt, run `make update-keys`.
5. Commit the updated `.sops.yaml` and re-encrypted files.

To revoke a laptop, remove its recipient and run `make update-keys`. If the
private key may have been copied, also rotate the Talos/Kubernetes credentials —
removing an age recipient cannot revoke ciphertext already downloaded.
