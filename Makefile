SOPS ?= sops
SOPS_AGE_KEY_FILE ?= $(HOME)/.config/sops/age/keys.txt
DECRYPTED_DIR ?= .decrypted
TALHELPER ?= talhelper

export SOPS_AGE_KEY_FILE

# Every committed SOPS file: the legacy/full configs under config/ plus the
# talhelper cluster secret at the repo root.
ENCRYPTED_FILES := $(wildcard config/*.sops.yaml) $(wildcard talsecret.sops.yaml)
DECRYPTED_FILES := $(patsubst config/%.sops.yaml,$(DECRYPTED_DIR)/%.yaml,$(wildcard config/*.sops.yaml))

.PHONY: audit decrypt clean verify update-keys genconfig validate

audit:
	@./scripts/audit-encryption.sh

decrypt: $(DECRYPTED_FILES)
	@echo "Decrypted files are in $(DECRYPTED_DIR)/"

$(DECRYPTED_DIR)/%.yaml: config/%.sops.yaml
	@umask 077; mkdir -p $(DECRYPTED_DIR); \
		$(SOPS) decrypt --output $@ $<; \
		chmod 600 $@

verify:
	@$(MAKE) --no-print-directory audit
	@for file in $(ENCRYPTED_FILES); do \
		$(SOPS) decrypt "$$file" >/dev/null || exit 1; \
	done
	@echo "All encrypted files decrypt successfully."

# Validate talconfig.yaml against the talhelper schema.
validate:
	@$(TALHELPER) validate talconfig talconfig.yaml

# Render per-node Talos machine configs into ./clusterconfig (gitignored;
# plaintext, contains secrets). talhelper reads talsecret.sops.yaml directly.
genconfig:
	@$(TALHELPER) genconfig
	@echo "Per-node configs generated in ./clusterconfig/ (gitignored)."
	@echo "ALWAYS dry-run before applying, e.g.:"
	@echo "  TALOSCONFIG=$(DECRYPTED_DIR)/talosconfig.yaml talosctl apply-config \\"
	@echo "    -e 192.168.1.180 -n <node-ip> --file clusterconfig/talos-homelab-<node>.yaml --dry-run"

update-keys:
	@for file in $(ENCRYPTED_FILES); do \
		$(SOPS) updatekeys --yes "$$file" || exit 1; \
	done

clean:
	rm -rf $(DECRYPTED_DIR) clusterconfig talconfig.json
