# Home Cluster Talos Configuration

This repository publishes the cluster's Talos and Kubernetes configuration while
encrypting credential-bearing values with
[SOPS](https://github.com/getsops/sops) and
[age](https://github.com/FiloSottile/age).

The files under `config/` remain readable and reviewable on GitHub. SOPS encrypts
tokens, secrets, private keys, certificates, cluster IDs, and client credentials
in place. The age private key is deliberately not stored in this repository.

## Security model

- Git stores public configuration plus ciphertext for sensitive YAML fields.
- The private age identity lives at `~/.config/sops/age/keys.txt`.
- Back up that private identity in a trusted password manager or encrypted vault.
- Anyone with the private identity can recover all cluster credentials.
- Losing every copy of the private identity makes the encrypted files unrecoverable.

This repository can be public, but review every change before pushing. SOPS only
protects fields matched by `encrypted_regex` in `.sops.yaml`; a credential added
under an unexpected field name could otherwise remain plaintext.

## Set up another laptop

Install the required tools:

```bash
brew install age sops yq talosctl kubectl
```

Restore the age identity from the password manager:

```bash
mkdir -p ~/.config/sops/age
chmod 700 ~/.config/sops/age
$EDITOR ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt
```

Confirm that the restored key has the recipient shown in `.sops.yaml`:

```bash
age-keygen -y ~/.config/sops/age/keys.txt
```

Make the key location available to direct `sops` commands:

```bash
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
```

Add that export to your shell profile. The `Makefile` already sets it for
commands run through `make`.

Then decrypt the working copies:

```bash
make decrypt
```

This creates ignored files in `.decrypted/`. Use them explicitly:

```bash
export TALOSCONFIG="$PWD/.decrypted/talosconfig.yaml"
export KUBECONFIG="$PWD/.decrypted/kubeconfig.yaml"
talosctl health --server=false
kubectl get nodes
```

Delete plaintext working copies when finished:

```bash
make clean
```

## Edit an encrypted file

SOPS decrypts into the editor and encrypts again on save:

```bash
sops config/worker.sops.yaml
```

Do not decrypt a secret to a tracked filename. Before every push, check:

```bash
git status
make verify
```

`make verify` first audits that every known non-empty sensitive field is SOPS
ciphertext, then confirms that all files decrypt successfully.

## Add a laptop with its own age key

Using a separate key per laptop allows one lost device to be revoked without
rotating every other device's key.

1. Generate `~/.config/sops/age/keys.txt` on the new laptop.
2. Run `age-keygen -y ~/.config/sops/age/keys.txt` there.
3. Add its public `age1...` recipient to the comma-separated `age` value in
   `.sops.yaml`.
4. On a machine that can already decrypt the files, run `make update-keys`.
5. Commit the updated `.sops.yaml` and encrypted files.

To revoke a laptop, remove its public recipient and run `make update-keys`.
If the private key may have been copied, rotate the Talos/Kubernetes credentials
as well; removing an age recipient cannot revoke ciphertext already downloaded.
