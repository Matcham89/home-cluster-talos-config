CLUSTER_NAME ?= kubegit
ENDPOINT ?= https://192.168.1.180:6443
# Live cluster OS version (Factory installer image tag).
TALOS_VERSION ?= v1.15.0
# Machine config schema version matching the live v1alpha1 config structure.
CONFIG_SCHEMA_VERSION ?= v1.13
K8S_VERSION ?= 1.38.0
SCHEMATIC_ID ?= e6d8e3e3098b55a821befb71e64a987523c3b5361690595de245b0efb17df244
INSTALL_IMAGE ?= factory.talos.dev/metal-installer/$(SCHEMATIC_ID):$(TALOS_VERSION)

# 1Password CLI defaults (override with OP_VAULT=... if using another vault).
OP_VAULT ?= Talos-Admin
OP_TALOSCONFIG_DOC ?= kubegit-talosconfig
OP_SECRETS_DOC ?= kubegit-secrets.yaml

# Optional local secrets path; if absent, `make render` fetches via 1Password CLI into a temp dir.
SECRETS_FILE ?=
RENDERED_DIR ?= rendered

NODES := control-01 control-02 control-03

.PHONY: connect render validate check clean

connect:
	@umask 077; mkdir -p "$(HOME)/.talos"
	op document get "$(OP_TALOSCONFIG_DOC)" --vault "$(OP_VAULT)" --out-file "$(HOME)/.talos/config" --force
	talosctl -e 192.168.1.180 -n 192.168.1.181,192.168.1.182,192.168.1.183 version
	talosctl kubeconfig --nodes 192.168.1.181 --force
	kubectl get nodes -o wide

render:
	@umask 077; \
	TMPDIR=$$(mktemp -d); \
	trap 'rm -rf "$$TMPDIR"' EXIT; \
	if [ -n "$(SECRETS_FILE)" ]; then \
		SECRETS_PATH="$(SECRETS_FILE)"; \
	elif [ -f secrets.yaml ]; then \
		SECRETS_PATH="secrets.yaml"; \
	else \
		SECRETS_PATH="$$TMPDIR/secrets.yaml"; \
		op document get "$(OP_SECRETS_DOC)" --vault "$(OP_VAULT)" --out-file "$$SECRETS_PATH" --force; \
	fi; \
	talosctl gen config "$(CLUSTER_NAME)" "$(ENDPOINT)" \
		--with-secrets "$$SECRETS_PATH" \
		--talos-version "$(CONFIG_SCHEMA_VERSION)" \
		--kubernetes-version "$(K8S_VERSION)" \
		--install-image "$(INSTALL_IMAGE)" \
		--with-docs=false \
		--with-examples=false \
		--output "$$TMPDIR" --force; \
	awk '/^---$$/{exit} {print}' "$$TMPDIR/controlplane.yaml" > "$$TMPDIR/base.yaml"; \
	mkdir -p "$(RENDERED_DIR)"; \
	for node in $(NODES); do \
		talosctl machineconfig patch "$$TMPDIR/base.yaml" \
			--patch '[{"op":"remove","path":"/machine/install/disk"},{"op":"remove","path":"/machine/nodeLabels"}]' \
			--patch @patches/common.yaml \
			--patch "@patches/$$node.yaml" \
			-o "$(RENDERED_DIR)/$$node.yaml"; \
		chmod 600 "$(RENDERED_DIR)/$$node.yaml"; \
	done
	@echo "Rendered configs in $(RENDERED_DIR)/ (gitignored)."

validate:
	@for node in $(NODES); do \
		talosctl validate --config "$(RENDERED_DIR)/$$node.yaml" --mode metal || exit 1; \
	done

check:
	@./scripts/check-no-secrets.sh

clean:
	rm -rf "$(RENDERED_DIR)" controlplane.yaml worker.yaml
