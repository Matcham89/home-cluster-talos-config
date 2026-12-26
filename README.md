# Home Cluster Talos Configuration (`kubegit`)

Public, **secret-free** configuration for the 3-node bare-metal [Talos Linux](https://www.talos.dev/)
Kubernetes cluster (`kubegit`).

All three nodes run as combined **control-plane + worker** nodes
(`allowSchedulingOnControlPlanes: true`, zero taints, and
`node.kubernetes.io/exclude-from-external-load-balancers` removed) behind the shared Layer-2 VIP
**`192.168.1.180`**.

> **Secrets live in 1Password only — never in Git.**
> This repo intentionally contains **zero** PKI keys, certificates, `talosconfig`, `kubeconfig`, or
> `secrets.yaml`. Everything is fetched on demand via the [1Password CLI (`op`)](https://developer.1password.com/docs/cli/).

---

## Cluster overview

| Node | Static IP | Role | Disk (`wwid`) | NIC MAC (`enp1s0f0`) |
|---|---|---|---|---|
| `control-01` | `192.168.1.181` | control-plane + worker | `naa.50026b7784815864` (120 GB Kingston SATA) | `6c:4b:90:b3:0b:c7` |
| `control-02` | `192.168.1.182` | control-plane + worker | `naa.50026b7783701bb5` (120 GB Kingston SATA) | `6c:4b:90:9a:a7:e0` |
| `control-03` | `192.168.1.183` | control-plane + worker | `naa.502b2a201d1c1b1a` (120 GB Kingston SATA) | `6c:4b:90:9c:2c:8d` |

- **Talos Linux:** `v1.15.0` (Linux `7.3.10-talos`, `containerd://2.3.9`)
- **Kubernetes:** `v1.38.0`
- **Shared API VIP:** `192.168.1.180` (`https://192.168.1.180:6443` for Kubernetes; also valid as a Talos API endpoint `-e 192.168.1.180`)
- **Gateway / DNS:** `192.168.1.254`
- **Factory schematic:** `e6d8e3e3098b55a821befb71e64a987523c3b5361690595de245b0efb17df244` (see [schematic.yaml](schematic.yaml))
  - `siderolabs/cloudflared`, `siderolabs/drbd`, `siderolabs/gvisor`, `siderolabs/gvisor-debug`, `siderolabs/iscsi-tools`, `siderolabs/mdadm`, `siderolabs/util-linux-tools`, `siderolabs/zfs`

---

## Secrets in 1Password (`op` CLI)

Two documents are stored in 1Password (default vault `Talos-Admin`; override with `OP_VAULT=...`):

| 1Password Document Title | Purpose |
|---|---|
| `kubegit-talosconfig` | Admin Talos client credentials (connects `talosctl` and fetches `kubeconfig` from the cluster) |
| `kubegit-secrets.yaml` | Cluster PKI & tokens (fetched into a temp directory by `make render` — never saved to Git) |

### One-time upload to 1Password (from the machine holding the local files)

```bash
op vault create "Talos-Admin" --description "Root Talos & Kubernetes cluster admin PKI (human access only)"
cd ~/talos-config
op document create talosconfig \
  --title kubegit-talosconfig \
  --vault Talos-Admin
op document create secrets.yaml \
  --title kubegit-secrets.yaml \
  --vault Talos-Admin
```

To replace an existing document later (e.g. after rotating certs), use `op document edit` instead of `create`.

---

## Connecting from a new laptop

Your laptop must be able to reach `192.168.1.0/24` (same LAN or VPN) and have the 1Password app
with **CLI integration** enabled.

### 1. Install `op`, `talosctl` (`v1.15.0`), and `kubectl` (`v1.37+`)

```bash
brew install --cask 1password-cli
brew install kubernetes-cli

# macOS (Apple Silicon) — match cluster Talos version
V=v1.15.0
curl -fsSL -o /tmp/talosctl "https://github.com/siderolabs/talos/releases/download/$V/talosctl-darwin-arm64"
curl -fsSL -o /tmp/sha256sum.txt "https://github.com/siderolabs/talos/releases/download/$V/sha256sum.txt"
grep " talosctl-darwin-arm64$" /tmp/sha256sum.txt
shasum -a 256 /tmp/talosctl
install -m 755 /tmp/talosctl ~/.local/bin/talosctl
rm -f /tmp/talosctl /tmp/sha256sum.txt
```

### 2. Clone this repo and connect

```bash
git clone https://github.com/Matcham89/home-cluster-talos-config.git
cd home-cluster-talos-config
make connect
```

`make connect` uses `op document get` to restore `~/.talos/config` (`0600`), verifies Talos API
access across all three nodes via the shared VIP (`192.168.1.180`), pulls your admin `kubeconfig`
(`https://192.168.1.180:6443`) into `~/.kube/config`, and runs `kubectl get nodes -o wide`.

*(If your documents are in another vault, run `make connect OP_VAULT="Homelab"`.)*

---

## Rendering and applying config changes

Only needed when modifying node settings or rebuilding a node. `make render` automatically pulls
`kubegit-secrets.yaml` from 1Password via `op` into an ephemeral temp directory that is deleted
immediately after rendering.

```bash
# 1. Edit patches/common.yaml or patches/control-0{1,2,3}.yaml
# 2. Render & validate (pulls secrets.yaml via 1Password CLI automatically)
make render
make validate

# 3. Always dry-run against the live nodes before applying
talosctl apply-config -e 192.168.1.180 -n 192.168.1.181 --file rendered/control-01.yaml --dry-run
talosctl apply-config -e 192.168.1.180 -n 192.168.1.182 --file rendered/control-02.yaml --dry-run
talosctl apply-config -e 192.168.1.180 -n 192.168.1.183 --file rendered/control-03.yaml --dry-run

# 4. Apply one node at a time, checking etcd quorum between nodes:
#    talosctl etcd members -n 192.168.1.181

# 5. Clean up local rendered files when done
make clean
```

---

## Upgrading Talos or extensions

Roll **one node at a time** and verify etcd quorum between nodes (never pass `--wait=false`):

```bash
IMG="factory.talos.dev/metal-installer/e6d8e3e3098b55a821befb71e64a987523c3b5361690595de245b0efb17df244:v1.15.0"
talosctl upgrade --nodes 192.168.1.181 --image "$IMG"
talosctl etcd members --nodes 192.168.1.181
```

Upgrade Kubernetes afterward via `talosctl upgrade-k8s --nodes 192.168.1.181 --to <version>`.

---

## Pre-push secret check

Run before every commit/push to guarantee no secrets are tracked:

```bash
make check
```

## Repository layout

```
README.md                   # Setup, 1Password CLI workflow, and operations guide
Makefile                    # connect / render / validate / check / clean targets
schematic.yaml              # Talos Image Factory 8-extension schematic
patches/
  common.yaml               # Cluster-wide settings (Factory image, gVisor, schedulable CPs)
  control-01.yaml           # control-01 static IP, VIP, MAC, disk wwid
  control-02.yaml           # control-02 static IP, VIP, MAC, disk wwid
  control-03.yaml           # control-03 static IP, VIP, MAC, disk wwid
scripts/
  check-no-secrets.sh       # Verifies zero secret files or key material are tracked
```
