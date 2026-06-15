# PRD: Migrate Talos config management to talhelper (declarative, drift-free)

**Status:** Ready for hand-off · **Owner:** (assigned agent) · **Repo:** `home-cluster-talos-config`
**Cluster:** `talos-homelab` · Talos **v1.12.2**, kubelet **v1.35.0**

## Background / problem

This repo currently SOPS-encrypts **full, generated Talos machine configs** (`config/controlplane.sops.yaml`, `config/worker.sops.yaml`). Investigation found these are **stale single-node snapshots**, not a usable source of truth:

- `worker.yaml` is **worker-03's** config (hostname `worker-03`, IP `192.168.1.193`), kubelet **v1.34.1**.
- `controlplane.yaml` is **control-03's** config (hostname `control-03`, IP `192.168.1.183`), kubelet v1.34.1.
- Live cluster runs kubelet **v1.35.0** / Talos **v1.12.2** — the repo has drifted.
- `talosctl apply-config` of `worker.yaml` to worker-01 (dry-run) would **rename the node, change its IP, and downgrade kubelet** — proving the stored configs are dangerous to apply and represent only 2 of 6 nodes.
- `config/talosconfig.sops.yaml` lists endpoints `192.168.1.181–.183`, which are **not reachable** from the admin laptop; only the VIP **`192.168.1.180`** works (`talosctl -e 192.168.1.180 …`).
- The README documents decrypt/verify/key-rotation but **not** how to apply config changes, and doesn't warn that the stored full-configs must not be applied.

A node-level fix was already applied **live** and persisted: `machine.sysctls.user.max_user_namespaces = "65536"` on all 3 workers (`talosctl patch mc … --mode=no-reboot`) — required so gVisor (substrate/kagent actor sandboxes) can create user namespaces. This must be captured in the new declarative source so a node reinstall doesn't lose it.

## Goal

Adopt **talhelper** (https://github.com/budimanjojo/talhelper) as the single declarative source of truth: one `talconfig.yaml` defining the cluster + all nodes + patches, with SOPS+age for secrets. Eliminate drift; make `genconfig` reproduce each node's live config plus intended changes; document a safe apply workflow.

## Cluster facts (verified live)

| Node | Role | IP | hostname | install disk |
|---|---|---|---|---|
| control-01/02/03 | controlplane | .181/.182/.183 | control-0X | (capture from live) |
| worker-01/02/03 | worker | .191/.192/.193 | worker-0X | `/dev/sda` (worker) |

- Control-plane endpoint (cluster): `https://192.168.1.180:6443`. talosctl endpoint that works: `-e 192.168.1.180`.
- Pod subnet `10.244.0.0/16`, service subnet `10.96.0.0/12`, dnsDomain `cluster.local`, clusterName `talos-homelab`.
- Existing sysctls (workers): `net.ipv6.conf.enp1s0f0.accept_ra: "0"`, `net.ipv6.conf.enp1s0f0.autoconf: "0"`, **`user.max_user_namespaces: "65536"`** (already live).
- features in use: rbac, stableHostname, apidCheckExtKeyUsage, diskQuotaSupport, kubePrism (7445), hostDNS (forwardKubeDNSToHost). discovery: kubernetes registry disabled, service registry enabled.
- NIC `enp1s0f0`, static addressing, gateway `192.168.1.254`, nameservers 8.8.8.8/1.1.1.1/8.8.4.4/1.0.0.1.

## Requirements

1. **`talconfig.yaml`** defining the cluster + all 6 nodes (correct per-node hostname/IP/disk), pinned to Talos **v1.12.2** / kubelet **v1.35.0** / installer image matching live (`ghcr.io/siderolabs/installer:<live>` — capture it).
2. **Reuse the existing cluster secrets/PKI** — do NOT regenerate. Import `config/secrets.sops.yaml` (or the live secrets) into talhelper's `talsecret.sops.yaml`. Regenerating PKI would break the running cluster.
3. **Patches** carrying the non-default config: the worker sysctls including `user.max_user_namespaces: "65536"`, plus the net.ipv6 entries; the `features`/`discovery` settings; anything else present live but not a talhelper default.
4. **SOPS+age**: keep `.sops.yaml` recipient(s); talhelper natively supports sops. `make verify`-style audit must still pass.
5. **Fix `talosconfig` endpoints** → `192.168.1.180`.
6. **Rewrite `README.md`**: document the talhelper workflow (`talhelper genconfig`, `talhelper gencommand apply|upgrade`), the `-e 192.168.1.180` endpoint, the decrypt/verify steps, and a prominent note that the *old* full configs are deprecated/dangerous.

## Approach (must be non-destructive until verified)

1. Capture each node's live config as reference: `talosctl -e 192.168.1.180 -n <ip> get mc v1alpha1 -o jsonpath='{.spec}' > ref/<node>.yaml`.
2. Author `talconfig.yaml` + import existing secrets into `talsecret.sops.yaml`.
3. `talhelper genconfig` → per-node configs under `clusterconfig/` (gitignored or sops-encrypted per repo convention).
4. **Verify before any apply**: for each node, `talosctl apply-config -e 192.168.1.180 -n <ip> --file clusterconfig/<node>.yaml --dry-run` and confirm the diff shows **only intended changes** (the sysctl, nothing else) — NO hostname/IP/version regressions. This is the gate.
5. **Apply is gated on explicit user approval.** Only after clean dry-runs, apply per node with `--mode=auto` (sysctls need no reboot; flag anything that would reboot). Apply one node, verify health (`talosctl health`, `kubectl get nodes`), then proceed.
6. Update README; run the encryption audit; leave the repo in a committable state (user handles commits — no Claude co-author sign-off).

## Acceptance criteria

- `talhelper genconfig` reproduces every node's live config + the `user.max_user_namespaces` sysctl, verified by a clean `apply-config --dry-run` diff (sysctl-only delta).
- Secrets reused (cluster stays up; no PKI regen).
- `talosconfig` endpoints corrected to `.180`; `talosctl -e 192.168.1.180 health` works.
- README documents the full genconfig → verify → apply workflow.
- No live node mutated without a clean dry-run + user approval.

## Constraints / gotchas (learned the hard way)

- **Never apply the existing `config/worker.sops.yaml` / `controlplane.sops.yaml` wholesale** — they are stale single-node snapshots; applying reverts hostname/IP/kubelet.
- Use `-e 192.168.1.180` for all talosctl (the `.181–.183` endpoints are unreachable from the admin laptop).
- `.machine.sysctls` applies **without reboot** (`--mode=no-reboot` valid).
- The age private key is at `~/.config/sops/age/keys.txt`; `export SOPS_AGE_KEY_FILE=...`.
- Decrypted working copies live in `.decrypted/` (gitignored) via `make decrypt`.

## Out of scope

- The substrate **valkey stable-addressing** fragility and the **kagent agent-harness** tuning (heavy nemoclaw actor boot deadline) — handled separately in the `home-cluster` work.
