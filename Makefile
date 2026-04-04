# Makefile — local development commands
# PRODUCTION BUILDS HAPPEN IN GITHUB ACTIONS, NOT HERE.
# The packer-* targets are emergency-only escape hatches.

IMAGE_NAME    := aidev-sandbox
IMAGE_VERSION := $(shell date +%Y-%m-%d)
BUILD_DATE    := $(shell date -u +%Y-%m-%dT%H:%M:%SZ)

# ── Local development ──────────────────────────────────

.PHONY: build
build: ## Build the Docker image locally
	docker build \
		--build-arg BUILD_DATE=$(BUILD_DATE) \
		--build-arg IMAGE_VERSION=$(IMAGE_VERSION) \
		-t $(IMAGE_NAME):$(IMAGE_VERSION) \
		-t $(IMAGE_NAME):latest \
		.

.PHONY: build-no-cache
build-no-cache: ## Full rebuild (no Docker cache)
	docker build --no-cache \
		--build-arg BUILD_DATE=$(BUILD_DATE) \
		--build-arg IMAGE_VERSION=$(IMAGE_VERSION) \
		-t $(IMAGE_NAME):$(IMAGE_VERSION) \
		-t $(IMAGE_NAME):latest \
		.

# ── Local testing ──────────────────────────────────────

.PHONY: test
test: build ## Build and run smoke tests
	docker run --rm -v $(PWD)/test:/test $(IMAGE_NAME):latest bash /test/smoke-test.sh

.PHONY: shell
shell: build ## Build and drop into a shell as coder
	docker run --rm -it --user coder $(IMAGE_NAME):latest /bin/zsh

.PHONY: shell-root
shell-root: build ## Build and drop into a root shell (for debugging)
	docker run --rm -it $(IMAGE_NAME):latest /bin/bash

.PHONY: ssh-test
ssh-test: build ## Build, start SSH, and connect (full UX test)
	@echo "Starting container with SSH..."
	@docker rm -f aidev-test 2>/dev/null || true
	@ssh-keygen -R "[localhost]:2222" 2>/dev/null || true
	docker run -d --name aidev-test -p 2222:22 $(IMAGE_NAME):latest
	@sleep 2
	docker exec aidev-test bash -c "echo '$$(cat ~/.ssh/id_ed25519.pub)' >> /home/coder/.ssh/authorized_keys && chown coder:coder /home/coder/.ssh/authorized_keys"
	@echo ""
	@echo "Connect with: ssh -p 2222 coder@localhost"
	@echo "Stop with:    make ssh-stop"

.PHONY: ssh-stop
ssh-stop: ## Stop the SSH test container
	docker stop aidev-test && docker rm aidev-test

# ── Manifest helpers ───────────────────────────────────

.PHONY: diff
diff: ## Show what changed in the manifest since last commit
	@git diff HEAD~1 image-manifest.yml || echo "No changes to manifest"

.PHONY: versions
versions: build ## Show all installed tool versions
	docker run --rm --user coder $(IMAGE_NAME):latest bash -c ' \
		eval "$$(mise activate bash)" && \
		echo "── Languages ──" && \
		go version && node --version && ruby --version && python3 --version && (php --version >/dev/null 2>&1 || echo "(php not installed)") && \
		echo "" && echo "── AI tools ──" && \
		(claude --version 2>&1 || echo "(claude not installed)") && (codex --version 2>&1 || echo "(codex not installed)") && (aider --version >/dev/null 2>&1 || echo "(aider not installed)") \
	'

# ── Emergency only: local Packer builds ────────────────
# In normal operations, Packer runs in GitHub Actions.
# Use these ONLY if GitHub Actions is down and you need
# an emergency hotfix snapshot right now.

.PHONY: packer-init
packer-init:
	cd packer && packer init .

.PHONY: packer-validate
packer-validate: packer-init
	cd packer && packer validate .

.PHONY: packer-build
packer-build: test packer-validate ## ⚠️ EMERGENCY ONLY: Build Hetzner snapshot locally
	@echo "⚠️  WARNING: Production builds should run in GitHub Actions."
	@echo "   Use this only if GitHub Actions is down."
	@echo "   Press Ctrl+C to cancel, or wait 5 seconds to continue."
	@sleep 5
	cd packer && packer build -var "image_version=hotfix-$(IMAGE_VERSION)" .

# ── Help ───────────────────────────────────────────────

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

.DEFAULT_GOAL := help