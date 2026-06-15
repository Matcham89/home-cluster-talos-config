SOPS ?= sops
SOPS_AGE_KEY_FILE ?= $(HOME)/.config/sops/age/keys.txt
DECRYPTED_DIR ?= .decrypted

export SOPS_AGE_KEY_FILE

ENCRYPTED_FILES := $(wildcard config/*.sops.yaml)
DECRYPTED_FILES := $(patsubst config/%.sops.yaml,$(DECRYPTED_DIR)/%.yaml,$(ENCRYPTED_FILES))

.PHONY: audit decrypt clean verify update-keys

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

update-keys:
	@for file in $(ENCRYPTED_FILES); do \
		$(SOPS) updatekeys --yes "$$file" || exit 1; \
	done

clean:
	rm -rf $(DECRYPTED_DIR)
