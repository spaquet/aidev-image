# AI Dev Sandbox — Image Strategy & Build Guide

**Version:** 1.1
**Date:** March 24, 2026
**Companion documents:** PRD v1.1, Development Phases v1.0
**Changes in v1.1:** Restructured around Dockerfile-as-source-of-truth workflow. Added image-manifest.yml specification, multi-stage Dockerfile, Makefile, CI pipeline, and development workflow for adding/updating tools.

---

## Part 1: Docker vs. VM image — the trade-off

### Short answer

Use **both**, but in different roles. Docker is your build tool. The VM image is your delivery format. You build and test the image contents inside Docker on your Mac, then use Packer to bake the result into a Hetzner Cloud snapshot that becomes the actual VM your users SSH into.

### Why not just ship Docker containers to users?

It is tempting. Docker containers start in seconds, they are easy to version, and you already know how to use them. But for this product, containers are the wrong delivery format for several reasons.

**Isolation is weaker.** Docker containers share the host kernel. A container escape (which AI agents running arbitrary code make more likely than usual) gives the attacker access to the host and potentially to other users' containers. VMs have a hardware-enforced isolation boundary via the hypervisor. One user's VM cannot reach another user's VM even if the guest kernel is fully compromised. For a product whose entire value proposition is "your AI agent can't break anything important," this matters enormously.

**Networking is messier.** Containers need orchestration (Docker Compose, Kubernetes) and overlay networking to provide the "one machine, one IP, SSH in" simplicity you want. A VM is already a machine. It has an IP. SSH works out of the box. No port mapping, no NAT, no container networking concepts to hide from the user.

**Persistent storage is simpler.** VM block volumes are first-class infrastructure on every cloud provider. They attach, detach, snapshot, and resize with well-understood semantics. Container volumes (Docker volumes, bind mounts, CSI drivers in Kubernetes) add layers of abstraction that can lose data in surprising ways, especially when containers restart or get rescheduled.

**The user experience is "a real machine."** When a user SSHs in, they expect `ps aux` to show their processes, `htop` to show their CPU, `df -h` to show their disk. Containers leak host details, have cgroup-limited views, and behave subtly differently from a real machine. VMs are exactly what they appear to be.

**systemd works in VMs.** Several tools and LSP servers expect systemd. Running systemd inside Docker requires `--privileged` and hacks that defeat the purpose of containerization. In a VM, systemd is the native init system.

### Where Docker is valuable

Docker is excellent for the **image build pipeline**:

- You write a Dockerfile that installs everything (tools, languages, configs).
- You test it locally on your Mac (OrbStack runs Linux containers natively on Apple Silicon).
- You iterate quickly — rebuild a layer in seconds, not minutes.
- Once the Dockerfile produces a working environment, you translate it to a Packer build that creates a Hetzner snapshot.
- Your CI/CD pipeline can run the Docker build as a smoke test before triggering the Packer build.

Think of Docker as your development environment for developing the image. The Dockerfile is your "source code" for the golden image. Packer is your "compiler" that produces the VM snapshot.

### Recommended architecture

```
Dockerfile (source of truth for what's installed)
    │
    ├── Local testing (OrbStack on Mac, docker build + docker run + SSH in)
    │
    ├── CI smoke tests (GitHub Actions runs the Docker image, verifies tools)
    │
    └── Packer build (reads the same install scripts, builds a Hetzner snapshot)
            │
            └── Hetzner Cloud snapshot (what users actually boot as VMs)
```

The install scripts are shared between Docker and Packer. You write them once. Docker validates them fast. Packer produces the real artifact.

---

## Part 2: Building the image on macOS Apple Silicon with OrbStack

### Prerequisites

You need the following installed on your Mac:

```bash
# OrbStack (you already have this — it runs Linux VMs and Docker containers natively on ARM)
# Verify:
orb version

# Homebrew packages (only what you need locally)
brew install jq yq

# That's it. Packer and hcloud are NOT needed on your Mac.
# They run inside GitHub Actions only.
# If you ever need hcloud for manual snapshot inspection:
#   brew install hcloud  (optional, for debugging)
```

Packer and the Hetzner CLI (`hcloud`) are installed inside the GitHub Actions runners by the workflows themselves. You never need them locally unless you're debugging a snapshot issue directly — and even then, the Hetzner web console covers most needs.

### Project structure

```
aidev-image/
├── Dockerfile                     # THE SOURCE OF TRUTH — defines everything installed
├── Dockerfile.test                # Lightweight test runner (smoke tests inside container)
├── Makefile                       # Build, test, deploy commands
├── image-manifest.yml             # Version pins for every tool (Dockerfile reads this)
├── scripts/
│   ├── 01-system-base.sh          # OS updates, core packages
│   ├── 02-hardening.sh            # Security hardening (CIS Level 1)
│   ├── 03-user-setup.sh           # Create coder user, shell config
│   ├── 04-languages.sh            # mise + language runtimes
│   ├── 05-ai-tools.sh             # Claude Code, Codex, etc.
│   ├── 06-dev-tools.sh            # git CLIs, linters, productivity tools
│   ├── 07-db-clients.sh           # psql, mysql, mongosh, redis-cli, sqlite
│   ├── 08-lsp-servers.sh          # Language servers for code review
│   ├── 09-finalize.sh             # Cleanup, lock down
│   └── parse-manifest.sh          # Reads image-manifest.yml → exports env vars
├── config/
│   ├── sshd_config                # Hardened SSH daemon config
│   ├── nftables.conf              # Firewall rules
│   ├── sysctl-hardening.conf      # Kernel parameter hardening
│   ├── limits-coder.conf          # Resource limits for coder user
│   ├── audit-rules.txt            # auditd rules
│   ├── neovim/                    # Neovim config (init.lua + LSP setup)
│   └── motd.txt                   # Message of the day shown on SSH login
├── packer/
│   ├── image.pkr.hcl              # Packer template for Hetzner (reads same scripts)
│   ├── image-ovhcloud.pkr.hcl     # Packer template for OVHcloud (backup provider)
│   └── variables.pkrvars.hcl      # Variable overrides
├── test/
│   ├── smoke-test.sh              # Verify every tool works (runs inside Docker + VM)
│   └── security-audit.sh          # Verify hardening
├── .github/
│   └── workflows/
│       ├── daily-build.yml        # Nightly: build → test → Packer snapshot (PRODUCTION)
│       ├── pr-test.yml            # On PR: build → test (gate for merge)
│       └── hotfix-build.yml       # Manual trigger: emergency pin + rebuild
└── CHANGELOG.md                   # Auto-generated from manifest diffs
```

---

## The Dockerfile-as-source-of-truth system

This is the core workflow. Every tool, every version, every configuration in the golden image is defined in exactly one place and flows outward to every consumer.

### The contract

```
image-manifest.yml          ← You edit this to change versions
        │
        ▼
   Dockerfile               ← Reads the manifest, runs the scripts
        │
        ├──▶ docker build    ← Fast local testing (OrbStack, 5-10 min)
        │        │
        │        └──▶ docker run + smoke-test.sh  ← Validates everything works
        │
        ├──▶ CI pipeline     ← Builds the Docker image on every PR and nightly
        │        │
        │        └──▶ smoke-test.sh in CI  ← Gate: blocks merge if tests fail
        │
        └──▶ Packer          ← Same scripts, same manifest → Hetzner snapshot
                 │
                 └──▶ VM snapshot  ← What users actually boot
```

The rule is simple: **if it's not in the Dockerfile, it's not in the image.** The Dockerfile is the single authoritative specification. Packer does not add anything that Docker doesn't — it only changes the output format from container layer to VM snapshot.

### image-manifest.yml — the version pinning file

This is the file you edit when you want to change a tool version. The Dockerfile and scripts read it. You never hardcode a version inside a script.

```yaml
# image-manifest.yml — single source of truth for all tool versions
# Edit this file to update any tool. CI rebuilds the image automatically.

image:
  base: ubuntu:24.04
  name: aidev-sandbox
  maintainer: "your-email@example.com"

languages:
  go:
    version: "latest"              # mise resolves "latest" at build time
  node:
    version: "lts"                 # mise resolves "lts" to current LTS
  ruby:
    versions:
      - "3.4.9"                    # Primary (default)
      - "4.0.2"                    # Secondary (mise install, not default)
    default: "3.4.9"
    gems:
      rails: "~> 8.1"
      bundler: "latest"
  python:
    versions:
      - "3.14"                     # Primary (default)
      - "3.13"                     # Secondary
    default: "3.14"
  php:
    version: "latest"
    composer: true

ai_tools:
  claude_code:
    source: npm
    package: "@anthropic-ai/claude-code"
    version: "latest"
  codex:
    source: npm
    package: "@openai/codex"
    version: "latest"
  aider:
    source: pip
    package: "aider-chat"
    version: "latest"
  gemini_cli:
    source: npm
    package: "@google/gemini-cli"
    version: "latest"
    optional: true                 # Don't fail the build if unavailable

dev_tools:
  gh_cli: "latest"                 # GitHub CLI
  lazygit: "latest"
  delta: "latest"
  fzf: "latest"
  ripgrep: "latest"
  fd: "latest"
  bat: "latest"
  eza: "latest"
  jq: "latest"
  yq: "latest"
  neovim: "latest"
  tmux: "latest"
  httpie: "latest"
  just: "latest"
  shellcheck: "latest"
  pre_commit: "latest"
  direnv: "latest"

linters:
  ruby:
    - rubocop
    - brakeman
    - reek
  python:
    - ruff
    - bandit
    - mypy
  javascript:
    - eslint
    - "@biomejs/biome"
  go:
    - golangci-lint
  php:
    - phpstan
    - php-cs-fixer
  multi:
    - semgrep

lsp_servers:
  typescript: "typescript-language-server"
  python: "pyright"
  ruby:
    - solargraph
    - ruby-lsp
  go: "gopls"
  php: "intelephense"

db_clients:
  postgresql: true
  mysql: true
  mongodb: true                    # mongosh
  redis: true
  sqlite: true
```

### parse-manifest.sh — how scripts read the manifest

Scripts should not hardcode versions. Instead, they source this helper which reads the YAML and exports environment variables.

```bash
#!/usr/bin/env bash
# scripts/parse-manifest.sh — parses image-manifest.yml into env vars
# Requires: yq (installed in 01-system-base.sh)
#
# Usage in other scripts:
#   source /build/scripts/parse-manifest.sh
#   echo $LANG_GO_VERSION        # → "latest"
#   echo $LANG_RUBY_DEFAULT      # → "3.4.9"
#   echo $AI_CLAUDE_CODE_PACKAGE # → "@anthropic-ai/claude-code"

set -euo pipefail

MANIFEST="/build/image-manifest.yml"

if [ ! -f "$MANIFEST" ]; then
  echo "ERROR: image-manifest.yml not found at $MANIFEST"
  exit 1
fi

# Languages
export LANG_GO_VERSION=$(yq '.languages.go.version' "$MANIFEST")
export LANG_NODE_VERSION=$(yq '.languages.node.version' "$MANIFEST")
export LANG_RUBY_VERSIONS=$(yq '.languages.ruby.versions | join(" ")' "$MANIFEST")
export LANG_RUBY_DEFAULT=$(yq '.languages.ruby.default' "$MANIFEST")
export LANG_RAILS_VERSION=$(yq '.languages.ruby.gems.rails' "$MANIFEST")
export LANG_PYTHON_VERSIONS=$(yq '.languages.python.versions | join(" ")' "$MANIFEST")
export LANG_PYTHON_DEFAULT=$(yq '.languages.python.default' "$MANIFEST")
export LANG_PHP_VERSION=$(yq '.languages.php.version' "$MANIFEST")

# AI tools
export AI_CLAUDE_CODE_PACKAGE=$(yq '.ai_tools.claude_code.package' "$MANIFEST")
export AI_CLAUDE_CODE_VERSION=$(yq '.ai_tools.claude_code.version' "$MANIFEST")
export AI_CODEX_PACKAGE=$(yq '.ai_tools.codex.package' "$MANIFEST")
export AI_CODEX_VERSION=$(yq '.ai_tools.codex.version' "$MANIFEST")
export AI_AIDER_PACKAGE=$(yq '.ai_tools.aider.package' "$MANIFEST")
export AI_AIDER_VERSION=$(yq '.ai_tools.aider.version' "$MANIFEST")
export AI_GEMINI_PACKAGE=$(yq '.ai_tools.gemini_cli.package // ""' "$MANIFEST")
export AI_GEMINI_OPTIONAL=$(yq '.ai_tools.gemini_cli.optional // false' "$MANIFEST")

echo "[manifest] Parsed image-manifest.yml successfully"
```

### The Dockerfile — source of truth

This is the full production Dockerfile. It uses multi-stage builds so you can rebuild individual layers without re-running everything. Every `RUN` command sources the manifest parser.

```dockerfile
# ══════════════════════════════════════════════════════════
# AI Dev Sandbox — Golden Image Dockerfile
# THIS FILE IS THE SOURCE OF TRUTH.
# If it's not built here, it doesn't exist in the image.
# ══════════════════════════════════════════════════════════

FROM ubuntu:24.04 AS base

# ── Copy manifest and scripts first (cache-friendly ordering) ──
COPY image-manifest.yml /build/image-manifest.yml
COPY scripts/ /build/scripts/
COPY config/ /build/config/
RUN chmod +x /build/scripts/*.sh

# ══════════════════════════════════════════════════════════
# STAGE 1: System foundation
# Rarely changes. Cached most of the time.
# ══════════════════════════════════════════════════════════
FROM base AS system
RUN /build/scripts/01-system-base.sh

# ══════════════════════════════════════════════════════════
# STAGE 2: Security hardening
# Changes only when CIS benchmark rules are updated.
# ══════════════════════════════════════════════════════════
FROM system AS hardened
RUN /build/scripts/02-hardening.sh

# ══════════════════════════════════════════════════════════
# STAGE 3: User setup
# Changes rarely (shell config, directories).
# ══════════════════════════════════════════════════════════
FROM hardened AS user-setup
RUN /build/scripts/03-user-setup.sh

# ══════════════════════════════════════════════════════════
# STAGE 4: Language runtimes
# Changes when image-manifest.yml language versions change.
# This is the most expensive layer (~5-10 min).
# ══════════════════════════════════════════════════════════
FROM user-setup AS languages
RUN /build/scripts/04-languages.sh

# ══════════════════════════════════════════════════════════
# STAGE 5: AI tools
# Changes frequently (these tools update daily/weekly).
# Intentionally late in the build so earlier layers are cached.
# ══════════════════════════════════════════════════════════
FROM languages AS ai-tools
RUN /build/scripts/05-ai-tools.sh

# ══════════════════════════════════════════════════════════
# STAGE 6: Dev tools + linters + LSPs + DB clients
# Changes when tools are added/updated.
# ══════════════════════════════════════════════════════════
FROM ai-tools AS dev-tools
RUN /build/scripts/06-dev-tools.sh
RUN /build/scripts/07-db-clients.sh
RUN /build/scripts/08-lsp-servers.sh

# ══════════════════════════════════════════════════════════
# STAGE 7: Finalize
# Lock down, clean up, write metadata.
# ══════════════════════════════════════════════════════════
FROM dev-tools AS final
RUN /build/scripts/09-finalize.sh

# ── Write build metadata into the image ──
ARG BUILD_DATE
ARG IMAGE_VERSION
RUN echo "{\"version\":\"${IMAGE_VERSION:-dev}\",\"built_at\":\"${BUILD_DATE:-unknown}\",\"base\":\"ubuntu-24.04\"}" \
    > /etc/aidev-image.json

# ── Clean up build directory ──
RUN rm -rf /build

# ── Default: start SSH (for local testing) ──
EXPOSE 22
CMD ["/usr/sbin/sshd", "-D"]
```

**Why multi-stage matters for daily iteration:** When Claude Code ships a new version (which happens weekly), only Stage 5 and later rebuild. Stages 1–4 are fully cached. A daily rebuild that only touches AI tools takes 2–3 minutes instead of 15–20.

**Why the manifest is COPYed first:** Docker cache invalidation works top-down. If `image-manifest.yml` hasn't changed, and the scripts haven't changed, every stage is cached. If you edit only a version in the manifest, Docker re-runs from the first stage that uses the changed value. Structuring scripts to read the manifest at runtime (not at COPY time) means you can further optimize cache hits by splitting the manifest into per-stage fragments if needed later.

### How scripts use the manifest (updated pattern)

Every install script now begins by sourcing the manifest parser. Here's how `04-languages.sh` changes:

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[04] Installing language runtimes via mise..."

# ── Read versions from manifest ──
source /build/scripts/parse-manifest.sh

# ── Install mise system-wide ──
curl https://mise.run | sh
mv ~/.local/bin/mise /usr/local/bin/mise
chmod 755 /usr/local/bin/mise

# ── Install runtimes as coder user ──
su - coder << CODER_LANGS
set -euo pipefail
eval "\$(mise activate bash)"

# Go
mise use --global go@${LANG_GO_VERSION}
go version

# Node.js
mise use --global node@${LANG_NODE_VERSION}
node --version
npm install -g yarn pnpm

# Ruby (multiple versions from manifest)
for v in ${LANG_RUBY_VERSIONS}; do
  mise install ruby@\$v
done
mise use --global ruby@${LANG_RUBY_DEFAULT}
ruby --version
gem install rails -v "${LANG_RAILS_VERSION}" --no-document
gem install bundler --no-document

# Python (multiple versions from manifest)
for v in ${LANG_PYTHON_VERSIONS}; do
  mise install python@\$v
done
mise use --global python@${LANG_PYTHON_DEFAULT}
python3 --version
curl -LsSf https://astral.sh/uv/install.sh | sh

# PHP
mise use --global php@${LANG_PHP_VERSION}
php --version
curl -sS https://getcomposer.org/installer | php
mv composer.phar ~/.local/bin/composer
chmod +x ~/.local/bin/composer

CODER_LANGS

echo "[04] Language runtimes installed."
```

And `05-ai-tools.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[05] Installing AI coding CLI agents..."

# ── Read versions from manifest ──
source /build/scripts/parse-manifest.sh

su - coder << CODER_AI
set -euo pipefail
eval "\$(mise activate bash)"

# Claude Code
npm install -g ${AI_CLAUDE_CODE_PACKAGE}@${AI_CLAUDE_CODE_VERSION}

# Codex
npm install -g ${AI_CODEX_PACKAGE}@${AI_CODEX_VERSION}

# Aider
pip install --user ${AI_AIDER_PACKAGE}

# Gemini CLI (optional — don't fail build if unavailable)
if [ "${AI_GEMINI_OPTIONAL}" = "true" ]; then
  npm install -g ${AI_GEMINI_PACKAGE} 2>/dev/null || echo "[05] Gemini CLI not available, skipping (optional)"
else
  npm install -g ${AI_GEMINI_PACKAGE}
fi

CODER_AI

echo "[05] AI tools installed."
```

### Makefile — the developer interface

You should never type raw `docker build` commands. The Makefile encodes every workflow.

```makefile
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
		go version && node --version && ruby --version && python3 --version && php --version && \
		echo "" && echo "── AI tools ──" && \
		(claude --version 2>&1 || true) && (codex --version 2>&1 || true) && (aider --version 2>&1 || true) \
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
```

### smoke-test.sh — the gate

This script runs inside the Docker container (and later inside the VM) to verify every tool works. If any check fails, the build fails.

```bash
#!/usr/bin/env bash
set -euo pipefail

PASS=0
FAIL=0
ERRORS=""

check() {
  local name="$1"
  shift
  if su - coder -c "$*" > /dev/null 2>&1; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name"
    FAIL=$((FAIL + 1))
    ERRORS="$ERRORS\n  - $name: $*"
  fi
}

echo "═══ AI Dev Sandbox — Smoke Test ═══"
echo ""

echo "Languages:"
check "go"          "go version"
check "node"        "node --version"
check "npm"         "npm --version"
check "ruby-3.4"    "mise exec ruby@3.4.9 -- ruby --version"
check "ruby-4.0"    "mise exec ruby@4.0.2 -- ruby --version"
check "rails"       "mise exec ruby@3.4.9 -- rails --version"
check "python-3.14" "mise exec python@3.14 -- python3 --version"
check "python-3.13" "mise exec python@3.13 -- python3 --version"
check "php"         "php --version"
check "composer"    "composer --version"

echo ""
echo "AI tools:"
check "claude-code" "claude --version 2>&1 || claude-code --version 2>&1"
check "codex"       "codex --version 2>&1 || codex-cli --version 2>&1"
check "aider"       "aider --version"

echo ""
echo "Dev tools:"
check "git"         "git --version"
check "gh"          "gh --version"
check "lazygit"     "lazygit --version"
check "tmux"        "tmux -V"
check "nvim"        "nvim --version | head -1"
check "fzf"         "fzf --version"
check "rg"          "rg --version"
check "fd"          "fd --version"
check "bat"         "bat --version"
check "jq"          "jq --version"
check "just"        "just --version"
check "delta"       "delta --version"
check "httpie"      "http --version"
check "direnv"      "direnv version"

echo ""
echo "Linters:"
check "rubocop"     "rubocop --version"
check "brakeman"    "brakeman --version"
check "ruff"        "ruff --version"
check "eslint"      "eslint --version"
check "golangci"    "golangci-lint --version"
check "semgrep"     "semgrep --version"
check "shellcheck"  "shellcheck --version"

echo ""
echo "LSP servers:"
check "ts-lsp"      "typescript-language-server --version"
check "pyright"     "pyright --version"
check "gopls"       "gopls version"
check "solargraph"  "solargraph --version"

echo ""
echo "DB clients:"
check "psql"        "psql --version"
check "mysql"       "mysql --version 2>&1"
check "mongosh"     "mongosh --version"
check "redis-cli"   "redis-cli --version"
check "sqlite3"     "sqlite3 --version"

echo ""
echo "Security (should all fail for coder):"
if su - coder -c "sudo echo test" > /dev/null 2>&1; then
  echo "  ✗ sudo should be denied"
  FAIL=$((FAIL + 1))
else
  echo "  ✓ sudo denied"
  PASS=$((PASS + 1))
fi

if su - coder -c "apt-get update" > /dev/null 2>&1; then
  echo "  ✗ apt-get should be denied"
  FAIL=$((FAIL + 1))
else
  echo "  ✓ apt-get denied"
  PASS=$((PASS + 1))
fi

echo ""
echo "═══════════════════════════════════"
echo "  Results: $PASS passed, $FAIL failed"
echo "═══════════════════════════════════"

if [ $FAIL -gt 0 ]; then
  echo ""
  echo "Failed checks:$ERRORS"
  exit 1
fi
```

### CI pipeline — GitHub Actions is the production path

Your Mac is for development. GitHub Actions is the only thing that creates production snapshots. This is non-negotiable — you never run Packer from your laptop in production.

```
YOUR MAC (development only)         GITHUB ACTIONS (production)
────────────────────────────        ─────────────────────────────
make build   (iterate fast)         ← triggered by push/merge/schedule
make test    (verify locally)
make shell   (explore, debug)       docker build (same Dockerfile)
                                    smoke-test.sh (same tests)
git push ──────────────────────▶    if pass → packer build → snapshot
                                    if fail → Slack alert, stop
                                    changelog → commit back to repo
```

The local `make packer-build` command exists solely as an emergency escape hatch — if GitHub Actions is down and you need a hotfix snapshot immediately. In normal operations, you never use it.

#### .github/workflows/daily-build.yml

This is the main production pipeline. Runs every night and can be triggered manually.

```yaml
# .github/workflows/daily-build.yml
name: Daily image build

on:
  schedule:
    - cron: '0 2 * * *'           # 02:00 UTC daily
  workflow_dispatch:                # Manual trigger from GitHub UI
    inputs:
      force_no_cache:
        description: 'Force full rebuild (no Docker cache)'
        required: false
        type: boolean
        default: false

env:
  IMAGE_NAME: aidev-sandbox
  IMAGE_VERSION: ${{ github.run_id }}-${{ github.run_number }}

jobs:
  # ─── Stage 1: Build and test the Docker image ───
  build-and-test:
    runs-on: ubuntu-latest
    outputs:
      image_version: ${{ steps.meta.outputs.version }}
    steps:
      - uses: actions/checkout@v4

      - name: Set image version
        id: meta
        run: echo "version=$(date +%Y-%m-%d)-${GITHUB_SHA::7}" >> $GITHUB_OUTPUT

      - name: Build Docker image
        run: |
          CACHE_FLAG=""
          if [ "${{ inputs.force_no_cache }}" = "true" ]; then
            CACHE_FLAG="--no-cache"
          fi
          docker build $CACHE_FLAG \
            --build-arg BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ) \
            --build-arg IMAGE_VERSION=${{ steps.meta.outputs.version }} \
            -t $IMAGE_NAME:${{ steps.meta.outputs.version }} \
            -t $IMAGE_NAME:latest \
            .

      - name: Run smoke tests
        run: |
          docker run --rm $IMAGE_NAME:latest bash /build/test/smoke-test.sh 2>/dev/null || \
          docker run --rm -v $PWD/test:/test $IMAGE_NAME:latest bash /test/smoke-test.sh

      - name: Upload test results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: smoke-test-results
          path: test-results/

  # ─── Stage 2: Build Hetzner snapshot (only if tests pass) ───
  build-snapshot:
    needs: build-and-test
    runs-on: ubuntu-latest
    if: success()
    steps:
      - uses: actions/checkout@v4

      - name: Install Packer
        run: |
          curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
          echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
          sudo apt-get update && sudo apt-get install -y packer

      - name: Init Packer plugins
        working-directory: packer
        run: packer init .

      - name: Validate Packer template
        working-directory: packer
        run: packer validate .

      - name: Build Hetzner snapshot
        working-directory: packer
        env:
          HCLOUD_TOKEN: ${{ secrets.HCLOUD_TOKEN }}
        run: |
          packer build \
            -var "image_version=${{ needs.build-and-test.outputs.image_version }}" \
            image.pkr.hcl

      # Optional: also build OVHcloud backup snapshot
      # - name: Build OVHcloud snapshot
      #   working-directory: packer
      #   env:
      #     OVH_APPLICATION_KEY: ${{ secrets.OVH_APP_KEY }}
      #     OVH_APPLICATION_SECRET: ${{ secrets.OVH_APP_SECRET }}
      #     OVH_CONSUMER_KEY: ${{ secrets.OVH_CONSUMER_KEY }}
      #   run: packer build -var "image_version=${{ needs.build-and-test.outputs.image_version }}" image-ovhcloud.pkr.hcl

  # ─── Stage 3: Generate changelog and notify ───
  post-build:
    needs: [build-and-test, build-snapshot]
    runs-on: ubuntu-latest
    if: success()
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 2          # Need previous commit for diff

      - name: Generate changelog entry
        run: |
          echo "## ${{ needs.build-and-test.outputs.image_version }}" >> CHANGELOG.md
          echo "" >> CHANGELOG.md
          echo "Built: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> CHANGELOG.md
          echo "" >> CHANGELOG.md
          # Show what changed in the manifest
          if git diff HEAD~1 -- image-manifest.yml | grep -q '^[+-]'; then
            echo "### Manifest changes" >> CHANGELOG.md
            echo '```diff' >> CHANGELOG.md
            git diff HEAD~1 -- image-manifest.yml | grep '^[+-]' | grep -v '^[+-][+-]' >> CHANGELOG.md
            echo '```' >> CHANGELOG.md
          else
            echo "No manifest changes (daily auto-update of 'latest' tools)." >> CHANGELOG.md
          fi
          echo "" >> CHANGELOG.md

      - name: Commit changelog
        run: |
          git config user.name "github-actions[bot]"
          git config user.email "github-actions[bot]@users.noreply.github.com"
          git add CHANGELOG.md
          git commit -m "chore: image build ${{ needs.build-and-test.outputs.image_version }}" || true
          git push || true

  # ─── Failure notification ───
  notify-failure:
    needs: [build-and-test, build-snapshot]
    runs-on: ubuntu-latest
    if: failure()
    steps:
      - name: Send Slack notification
        env:
          SLACK_WEBHOOK: ${{ secrets.SLACK_WEBHOOK_URL }}
        run: |
          curl -X POST "$SLACK_WEBHOOK" \
            -H 'Content-type: application/json' \
            -d "{
              \"text\": \"🚨 AI Dev Sandbox image build FAILED\nRun: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}\nKeeping previous snapshot as 'latest'.\"
            }" 2>/dev/null || echo "Slack notification failed (webhook not configured)"
```

#### .github/workflows/pr-test.yml

Runs on every PR that touches image-related files. Must pass before merge.

```yaml
# .github/workflows/pr-test.yml
name: Test image on PR

on:
  pull_request:
    paths:
      - 'Dockerfile'
      - 'image-manifest.yml'
      - 'scripts/**'
      - 'config/**'
      - 'test/**'
      - 'Makefile'

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Build Docker image
        run: make build

      - name: Run smoke tests
        run: make test

      - name: Verify manifest is parseable
        run: |
          docker run --rm aidev-sandbox:latest bash -c \
            "source /build/scripts/parse-manifest.sh && echo 'Go: \$LANG_GO_VERSION, Ruby: \$LANG_RUBY_DEFAULT, Python: \$LANG_PYTHON_DEFAULT'"

      - name: Check security hardening
        run: |
          # Verify coder cannot sudo
          docker run --rm --user coder aidev-sandbox:latest sudo echo "FAIL" 2>&1 && exit 1 || echo "✓ sudo denied"
          # Verify apt is blocked
          docker run --rm --user coder aidev-sandbox:latest apt-get update 2>&1 && exit 1 || echo "✓ apt-get denied"
```

#### .github/workflows/hotfix-build.yml

For emergency rebuilds when you need to pin a broken tool and deploy immediately.

```yaml
# .github/workflows/hotfix-build.yml
name: Hotfix image build

on:
  workflow_dispatch:
    inputs:
      reason:
        description: 'Reason for hotfix (e.g., "pin claude-code to 1.5.9")'
        required: true
        type: string

env:
  IMAGE_NAME: aidev-sandbox

jobs:
  hotfix:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Log hotfix reason
        run: echo "🔥 HOTFIX — ${{ inputs.reason }}"

      - name: Build (no cache to ensure fresh state)
        run: make build-no-cache

      - name: Run smoke tests
        run: make test

      - name: Install Packer
        run: |
          curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
          echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
          sudo apt-get update && sudo apt-get install -y packer

      - name: Build snapshot
        working-directory: packer
        env:
          HCLOUD_TOKEN: ${{ secrets.HCLOUD_TOKEN }}
        run: |
          packer init .
          packer build -var "image_version=hotfix-$(date +%Y-%m-%d-%H%M)" image.pkr.hcl

      - name: Notify success
        env:
          SLACK_WEBHOOK: ${{ secrets.SLACK_WEBHOOK_URL }}
        run: |
          curl -X POST "$SLACK_WEBHOOK" \
            -H 'Content-type: application/json' \
            -d "{\"text\": \"✅ Hotfix deployed: ${{ inputs.reason }}\"}" 2>/dev/null || true
```

#### GitHub secrets you need to configure

Go to your repo → Settings → Secrets and variables → Actions → New repository secret:

| Secret | Purpose |
|---|---|
| `HCLOUD_TOKEN` | Hetzner Cloud API token (for Packer to create snapshots) |
| `SLACK_WEBHOOK_URL` | Slack incoming webhook URL (for build notifications) |
| `OVH_APP_KEY` | OVHcloud API key (backup provider, optional) |
| `OVH_APP_SECRET` | OVHcloud API secret (backup provider, optional) |
| `OVH_CONSUMER_KEY` | OVHcloud consumer key (backup provider, optional) |

#### Branch protection rules

On the `main` branch, enable:

- Require pull request reviews before merging (at least 1 — even if it's just you reviewing your own PR after CI passes).
- Require status checks to pass before merging → select "Test image on PR."
- Do not allow bypassing the above settings.

This ensures no code reaches main without passing the Docker build + smoke tests, which means the nightly Packer build always starts from a known-good state.

---

## Development workflow — how to add or update tools

### Adding a new tool

1. **Edit `image-manifest.yml`** — add the tool under the appropriate section.
2. **Edit the relevant script** — add the install commands, reading the version from the manifest via `parse-manifest.sh`.
3. **Edit `test/smoke-test.sh`** — add a check for the new tool.
4. **Run `make test`** — verify it builds and passes locally.
5. **Commit all three files together** — manifest, script, and test are always updated as a unit.
6. **PR triggers CI** — the `pr-test.yml` workflow builds the image and runs smoke tests.
7. **Merge to main** — the next daily build (or manual trigger) creates a new Hetzner snapshot.

### Updating a version

1. **Edit `image-manifest.yml`** — change the version number.
2. **Run `make test`** — verify the new version works. Docker cache means only the affected stage rebuilds.
3. **Commit and push.** That's it. No script changes needed if you're just bumping a version.

### Daily builds (automated)

The daily build at 02:00 UTC does this automatically:

1. Pull the repo (which contains `image-manifest.yml` with `latest` for most tools).
2. `docker build` resolves `latest` to the actual latest version at build time.
3. Smoke tests run inside the container.
4. If green → Packer builds a Hetzner snapshot tagged with today's date.
5. If red → alert, keep yesterday's snapshot as "latest."

Because most tools are pinned to `latest` in the manifest, the daily build automatically picks up new versions of Claude Code, Codex, etc. without any human intervention. If a tool breaks, you pin it to a specific version in the manifest and push — the next build uses the pinned version.

### Pinning a broken tool

If Claude Code 1.6.0 ships with a bug:

```yaml
# image-manifest.yml — pin to last known good
ai_tools:
  claude_code:
    source: npm
    package: "@anthropic-ai/claude-code"
    version: "1.5.9"   # was "latest" — pinned due to bug in 1.6.0
```

Commit, push, then trigger the **Hotfix build** workflow from GitHub Actions (Actions tab → "Hotfix image build" → Run workflow → enter reason). The snapshot is rebuilt in ~15 minutes with the pinned version. When the bug is fixed upstream, change back to `latest` and push.

### What the Dockerfile does NOT do

The Dockerfile is for building the image. It does not:

- **Inject user SSH keys** — that happens at VM boot time via cloud-init or an operator job.
- **Configure API keys** — users do this themselves in their home directory.
- **Set the hostname** — Hetzner sets this from the server name at creation time.
- **Attach volumes** — infrastructure concern handled by Terraform/API.
- **Configure port exposure** — handled by the SSH gateway / reverse proxy.

These are runtime concerns, not build-time concerns. The Dockerfile's job is to produce a complete, tested, hardened environment — everything else is orchestration.

---

### Step 1: System base (scripts/01-system-base.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# ── Full system update ──
apt-get update
apt-get upgrade -y
apt-get dist-upgrade -y

# ── Core system packages ──
apt-get install -y \
  build-essential \
  curl \
  wget \
  git \
  git-lfs \
  unzip \
  zip \
  tar \
  gzip \
  bzip2 \
  xz-utils \
  ca-certificates \
  gnupg \
  lsb-release \
  software-properties-common \
  apt-transport-https \
  locales \
  tzdata \
  openssh-server \
  tmux \
  zsh \
  htop \
  btop \
  tree \
  less \
  man-db \
  file \
  strace \
  iproute2 \
  dnsutils \
  net-tools \
  iputils-ping \
  libssl-dev \
  libffi-dev \
  libreadline-dev \
  libyaml-dev \
  libxml2-dev \
  libxslt1-dev \
  libncurses5-dev \
  libgdbm-dev \
  libgmp-dev \
  zlib1g-dev \
  pkg-config \
  autoconf \
  automake \
  libtool \
  cmake \
  libpq-dev \
  libmysqlclient-dev \
  libsqlite3-dev

# ── Locale ──
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# ── Timezone ──
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
echo "UTC" > /etc/timezone

# ── Git LFS ──
git lfs install --system

echo "[01] System base complete."
```

### Step 2: Security hardening (scripts/02-hardening.sh)

This is the most critical script. It implements CIS Benchmark Level 1 for Ubuntu 24.04 Server, plus additional hardening specific to our use case.

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[02] Starting security hardening..."

# ═══════════════════════════════════════════════════════
# KERNEL HARDENING (sysctl)
# CIS Benchmark 3.x — Network Parameters
# ═══════════════════════════════════════════════════════

cat > /etc/sysctl.d/99-aidev-hardening.conf << 'SYSCTL'
# ── Network security ──
# Disable IP forwarding (CIS 3.1.1)
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0

# Disable source routing (CIS 3.2.1)
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0

# Disable ICMP redirects (CIS 3.2.2)
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# Disable secure ICMP redirects (CIS 3.2.3)
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0

# Log martian packets (CIS 3.2.4)
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# Ignore broadcast ICMP (CIS 3.2.5)
net.ipv4.icmp_echo_ignore_broadcasts = 1

# Ignore bogus ICMP errors (CIS 3.2.6)
net.ipv4.icmp_ignore_bogus_error_responses = 1

# Enable reverse path filtering (CIS 3.2.7)
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Enable TCP SYN cookies (CIS 3.2.8)
net.ipv4.tcp_syncookies = 1

# Disable IPv6 router advertisements (CIS 3.2.9)
net.ipv6.conf.all.accept_ra = 0
net.ipv6.conf.default.accept_ra = 0

# ── Kernel security ──
# Restrict dmesg (CIS 1.5.2)
kernel.dmesg_restrict = 1

# Restrict kernel pointers (CIS 1.5.3)
kernel.kptr_restrict = 2

# Enable ASLR (CIS 1.5.4)
kernel.randomize_va_space = 2

# Restrict ptrace (prevent process snooping)
kernel.yama.ptrace_scope = 2

# Restrict unprivileged user namespaces (prevents container escapes)
kernel.unprivileged_userns_clone = 0

# Restrict BPF (CIS 1.5.1)
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2

# Restrict loading kernel modules (after boot)
kernel.modules_disabled = 1

# ── Memory protection ──
# Restrict core dumps (CIS 1.5.5)
fs.suid_dumpable = 0

# Protect symlinks and hardlinks (CIS 1.1.10)
fs.protected_symlinks = 1
fs.protected_hardlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2
SYSCTL

sysctl --system

# ═══════════════════════════════════════════════════════
# SSH HARDENING
# CIS Benchmark 5.2 — SSH Server Configuration
# ═══════════════════════════════════════════════════════

cat > /etc/ssh/sshd_config.d/99-aidev-hardened.conf << 'SSHD'
# ── Authentication ──
PermitRootLogin no
PasswordAuthentication no
PermitEmptyPasswords no
ChallengeResponseAuthentication no
KbdInteractiveAuthentication no
UsePAM yes

# ── Key exchange and ciphers (modern only) ──
KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
HostKeyAlgorithms ssh-ed25519,rsa-sha2-512,rsa-sha2-256

# ── Session security ──
MaxAuthTries 3
MaxSessions 10
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2

# ── Access control ──
AllowUsers coder
DenyUsers root
AllowAgentForwarding yes
AllowTcpForwarding yes
X11Forwarding no
PermitTunnel no
GatewayPorts no
PermitUserEnvironment no

# ── Logging ──
LogLevel VERBOSE
SyslogFacility AUTH

# ── Misc ──
Banner /etc/ssh/banner
PrintMotd no
PrintLastLog yes
TCPKeepAlive yes
Compression no
StrictModes yes
SSHD

# SSH login banner (security warning)
cat > /etc/ssh/banner << 'BANNER'
╔══════════════════════════════════════════════════════╗
║  AI Dev Sandbox — Managed Development Environment   ║
║  Unauthorized access is prohibited and logged.      ║
╚══════════════════════════════════════════════════════╝
BANNER

# ═══════════════════════════════════════════════════════
# FIREWALL (nftables)
# CIS Benchmark 3.4 — Firewall Configuration
# ═══════════════════════════════════════════════════════

apt-get install -y nftables
systemctl enable nftables

cat > /etc/nftables.conf << 'NFT'
#!/usr/sbin/nft -f
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority 0; policy drop;

        # Allow established/related connections
        ct state established,related accept

        # Allow loopback
        iifname "lo" accept

        # Drop invalid
        ct state invalid drop

        # Allow SSH (rate limited: 10 new connections per minute)
        tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
        tcp dport 22 ct state new drop

        # Allow ICMP (ping) with rate limiting
        ip protocol icmp limit rate 5/second burst 10 packets accept
        ip6 nexthdr icmpv6 limit rate 5/second burst 10 packets accept

        # Log and drop everything else
        limit rate 5/minute log prefix "[nftables-drop] " drop
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy accept;
        # Allow all outbound (for git, APIs, package managers, DB connections)
    }
}
NFT

# ═══════════════════════════════════════════════════════
# FILESYSTEM HARDENING
# CIS Benchmark 1.1 — Filesystem Configuration
# ═══════════════════════════════════════════════════════

# Restrict /tmp (noexec, nosuid, nodev)
cat >> /etc/fstab << 'FSTAB'
tmpfs /tmp tmpfs defaults,noexec,nosuid,nodev,size=2G 0 0
tmpfs /dev/shm tmpfs defaults,noexec,nosuid,nodev 0 0
FSTAB

# Disable unused filesystems (CIS 1.1.1)
cat > /etc/modprobe.d/aidev-filesystems.conf << 'MODPROBE'
install cramfs /bin/true
install freevxfs /bin/true
install hfs /bin/true
install hfsplus /bin/true
install jffs2 /bin/true
install udf /bin/true
install usb-storage /bin/true
MODPROBE

# Disable unused network protocols
cat > /etc/modprobe.d/aidev-protocols.conf << 'MODPROBE'
install dccp /bin/true
install sctp /bin/true
install rds /bin/true
install tipc /bin/true
MODPROBE

# ═══════════════════════════════════════════════════════
# AUDIT FRAMEWORK
# CIS Benchmark 4.1 — Configure System Accounting
# ═══════════════════════════════════════════════════════

apt-get install -y auditd audispd-plugins

cat > /etc/audit/rules.d/aidev.rules << 'AUDIT'
# Delete all existing rules
-D

# Set buffer size
-b 8192

# Failure mode: 1 = printk, 2 = panic
-f 1

# Monitor time changes (CIS 4.1.3)
-a always,exit -F arch=b64 -S adjtimex -S settimeofday -k time-change
-a always,exit -F arch=b64 -S clock_settime -k time-change
-w /etc/localtime -p wa -k time-change

# Monitor user/group changes (CIS 4.1.4)
-w /etc/group -p wa -k identity
-w /etc/passwd -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/security/opasswd -p wa -k identity

# Monitor network config changes (CIS 4.1.5)
-a always,exit -F arch=b64 -S sethostname -S setdomainname -k system-locale
-w /etc/issue -p wa -k system-locale
-w /etc/issue.net -p wa -k system-locale
-w /etc/hosts -p wa -k system-locale

# Monitor login events (CIS 4.1.6)
-w /var/log/faillog -p wa -k logins
-w /var/log/lastlog -p wa -k logins
-w /var/log/tallylog -p wa -k logins

# Monitor session initiation (CIS 4.1.7)
-w /var/run/utmp -p wa -k session
-w /var/log/wtmp -p wa -k logins
-w /var/log/btmp -p wa -k logins

# Monitor sudo usage (CIS 4.1.8)
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers

# Monitor SSH config changes
-w /etc/ssh/sshd_config -p wa -k sshd
-w /etc/ssh/sshd_config.d/ -p wa -k sshd

# Monitor kernel module loading
-w /sbin/insmod -p x -k modules
-w /sbin/rmmod -p x -k modules
-w /sbin/modprobe -p x -k modules

# Make audit config immutable (requires reboot to change)
-e 2
AUDIT

systemctl enable auditd

# ═══════════════════════════════════════════════════════
# ADDITIONAL HARDENING
# ═══════════════════════════════════════════════════════

# Disable unnecessary services
systemctl disable --now avahi-daemon.service 2>/dev/null || true
systemctl disable --now cups.service 2>/dev/null || true
systemctl disable --now rpcbind.service 2>/dev/null || true
systemctl disable --now snapd.service 2>/dev/null || true
systemctl disable --now ModemManager.service 2>/dev/null || true

# Remove unnecessary packages
apt-get purge -y telnet rsh-client rsh-redone-client 2>/dev/null || true

# Set restrictive umask (CIS 5.4.4)
echo "umask 027" >> /etc/profile.d/aidev-umask.sh

# Restrict cron to root (CIS 5.1.8)
touch /etc/cron.allow
chmod 600 /etc/cron.allow
echo "root" > /etc/cron.allow
touch /etc/at.allow
chmod 600 /etc/at.allow
echo "root" > /etc/at.allow

# Set permissions on critical files (CIS 6.1.x)
chmod 644 /etc/passwd
chmod 640 /etc/shadow
chmod 644 /etc/group
chmod 640 /etc/gshadow
chown root:root /etc/passwd /etc/shadow /etc/group /etc/gshadow

# Password policy (even though we don't use passwords for SSH)
apt-get install -y libpam-pwquality
cat > /etc/security/pwquality.conf << 'PWQUALITY'
minlen = 14
dcredit = -1
ucredit = -1
ocredit = -1
lcredit = -1
PWQUALITY

# Restrict su to root only
echo "auth required pam_wheel.so use_uid" >> /etc/pam.d/su

# Core dumps disabled for coder user
cat > /etc/security/limits.d/aidev-coder.conf << 'LIMITS'
coder hard core 0
coder soft core 0
coder hard nproc 4096
coder soft nproc 2048
coder hard nofile 65536
coder soft nofile 32768
LIMITS

# Automatic security updates (unattended-upgrades)
apt-get install -y unattended-upgrades
cat > /etc/apt/apt.conf.d/20auto-upgrades << 'AUTOUPGRADE'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
AUTOUPGRADE

# AppArmor (CIS 1.6.1)
apt-get install -y apparmor apparmor-utils
systemctl enable apparmor

# fail2ban for SSH brute force protection
apt-get install -y fail2ban
cat > /etc/fail2ban/jail.local << 'FAIL2BAN'
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5
backend = systemd

[sshd]
enabled = true
port = ssh
filter = sshd
maxretry = 3
FAIL2BAN
systemctl enable fail2ban

echo "[02] Security hardening complete."
```

### Step 3: User setup (scripts/03-user-setup.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[03] Setting up coder user..."

# ── Create coder user ──
useradd -m -s /bin/zsh -G users coder

# ── Explicitly deny sudo ──
# Do NOT add coder to sudo group
# Remove sudo binary access for non-root
chmod 750 /usr/bin/sudo
chmod 750 /usr/bin/su
chmod 750 /usr/bin/pkexec

# ── Deny package manager access ──
# coder should not be able to run apt/dpkg
cat > /etc/sudoers.d/aidev-deny << 'SUDOERS'
# coder user has no sudo access whatsoever
coder ALL=(ALL) !ALL
SUDOERS
chmod 440 /etc/sudoers.d/aidev-deny

# ── Block apt/dpkg for non-root ──
dpkg-divert --local --rename --add /usr/bin/apt-get-original 2>/dev/null || true
cat > /usr/local/bin/apt-get-blocked << 'BLOCKED'
#!/bin/sh
echo "Error: Package management is not available. This is a managed environment."
echo "Use language-specific package managers (npm, pip, gem, etc.) instead."
exit 1
BLOCKED
chmod 755 /usr/local/bin/apt-get-blocked

# ── Install oh-my-zsh for coder ──
su - coder -c 'sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended'

# ── Configure zsh for coder ──
cat > /home/coder/.zshrc << 'ZSHRC'
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=(git fzf mise)
source $ZSH/oh-my-zsh.sh

# mise activation
eval "$(mise activate zsh)"

# Aliases
alias ll="eza -la --icons"
alias cat="bat --paging=never"
alias grep="rg"
alias find="fd"
alias lg="lazygit"
alias dc="cd"

# Environment
export EDITOR="nvim"
export VISUAL="nvim"
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"

# Path
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
ZSHRC
chown coder:coder /home/coder/.zshrc

# ── Create standard directories ──
su - coder -c "mkdir -p ~/.config ~/.local/bin ~/.ssh ~/.docs"
chmod 700 /home/coder/.ssh

# ── SSH authorized_keys placeholder ──
touch /home/coder/.ssh/authorized_keys
chmod 600 /home/coder/.ssh/authorized_keys
chown -R coder:coder /home/coder/.ssh

# ── MOTD ──
cat > /etc/motd << 'MOTD'

  ╔═══════════════════════════════════════════════════╗
  ║           AI Dev Sandbox                          ║
  ║  Your managed environment for AI-assisted coding  ║
  ╚═══════════════════════════════════════════════════╝

  Tools: claude, codex, aider | Languages: mise list
  Docs:  ~/.docs/             | Keys: configure in ~/.env
  Help:  cat /etc/aidev-help.txt

MOTD

echo "[03] User setup complete."
```

### Step 4: Language runtimes (scripts/04-languages.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[04] Installing language runtimes via mise..."

# ── Install mise system-wide ──
curl https://mise.run | sh
mv ~/.local/bin/mise /usr/local/bin/mise
chmod 755 /usr/local/bin/mise

# ── Install runtimes as coder user ──
su - coder << 'CODER_LANGS'
set -euo pipefail

# Activate mise
eval "$(mise activate bash)"

# ── Go (latest stable) ──
mise use --global go@latest
go version

# ── Node.js (LTS) ──
mise use --global node@lts
node --version
npm --version

# Install global npm tools
npm install -g yarn pnpm

# ── Ruby 3.4.9 (primary) + Ruby 4.0.2 (secondary) ──
mise use --global ruby@3.4.9
ruby --version

# Install Rails 8.1 on Ruby 3.4.9
gem install rails -v "~> 8.1" --no-document
gem install bundler --no-document

# Install Ruby 4.0.2 (available but not default)
mise install ruby@4.0.2

# ── Python 3.14 (primary) + Python 3.13 (secondary) ──
mise use --global python@3.14
python3 --version

# Install uv (modern Python package manager)
curl -LsSf https://astral.sh/uv/install.sh | sh

# Install Python 3.13 (available but not default)
mise install python@3.13

# ── PHP (latest stable) ──
mise use --global php@latest
php --version

# Install composer
curl -sS https://getcomposer.org/installer | php
mv composer.phar ~/.local/bin/composer
chmod +x ~/.local/bin/composer

CODER_LANGS

echo "[04] Language runtimes installed."
```

### Step 5: AI tools (scripts/05-ai-tools.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[05] Installing AI coding CLI agents..."

su - coder << 'CODER_AI'
set -euo pipefail
eval "$(mise activate bash)"

# ── Claude Code (Anthropic) ──
npm install -g @anthropic-ai/claude-code

# ── Codex (OpenAI) ──
npm install -g @openai/codex

# ── Aider (open source) ──
pip install --user aider-chat

# ── Gemini CLI (Google) — install if available ──
npm install -g @google/gemini-cli 2>/dev/null || echo "Gemini CLI not yet available via npm, skipping"

# ── OpenCode (open source) ──
go install github.com/opencode-ai/opencode@latest 2>/dev/null || echo "OpenCode install skipped"

echo "AI tools installed. Configure your API keys:"
echo "  Claude Code: export ANTHROPIC_API_KEY=sk-..."
echo "  Codex:       export OPENAI_API_KEY=sk-..."
echo "  Aider:       export ANTHROPIC_API_KEY=sk-..."

CODER_AI

echo "[05] AI tools installed."
```

### Step 6: Dev tools (scripts/06-dev-tools.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[06] Installing developer tools..."

# ── System-level tools (need root) ──

# GitHub CLI
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
  | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
  > /etc/apt/sources.list.d/github-cli.list
apt-get update
apt-get install -y gh

# fzf
apt-get install -y fzf

# ripgrep
apt-get install -y ripgrep

# fd-find
apt-get install -y fd-find
ln -sf /usr/bin/fdfind /usr/local/bin/fd

# bat
apt-get install -y bat
ln -sf /usr/bin/batcat /usr/local/bin/bat

# eza (modern ls)
apt-get install -y eza 2>/dev/null || {
  # Fallback: install from GitHub releases
  EZA_VERSION=$(curl -s https://api.github.com/repos/eza-community/eza/releases/latest | jq -r .tag_name)
  curl -Lo /tmp/eza.tar.gz "https://github.com/eza-community/eza/releases/download/${EZA_VERSION}/eza_$(uname -m)-unknown-linux-gnu.tar.gz"
  tar xzf /tmp/eza.tar.gz -C /usr/local/bin/
  rm /tmp/eza.tar.gz
}

# jq + yq
apt-get install -y jq
snap install yq 2>/dev/null || pip install yq --break-system-packages

# neovim (latest stable)
add-apt-repository -y ppa:neovim-ppa/stable
apt-get update
apt-get install -y neovim

# lazygit
LAZYGIT_VERSION=$(curl -s https://api.github.com/repos/jesseduffield/lazygit/releases/latest | jq -r .tag_name | tr -d 'v')
curl -Lo /tmp/lazygit.tar.gz "https://github.com/jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/lazygit_${LAZYGIT_VERSION}_Linux_arm64.tar.gz"
tar xzf /tmp/lazygit.tar.gz -C /usr/local/bin/ lazygit
rm /tmp/lazygit.tar.gz

# delta (git diff)
DELTA_VERSION=$(curl -s https://api.github.com/repos/dandavison/delta/releases/latest | jq -r .tag_name)
curl -Lo /tmp/delta.deb "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/git-delta_${DELTA_VERSION}_arm64.deb"
dpkg -i /tmp/delta.deb
rm /tmp/delta.deb

# pre-commit
pip install pre-commit --break-system-packages

# httpie
apt-get install -y httpie

# direnv
apt-get install -y direnv

# watchexec
curl -Lo /tmp/watchexec.tar.xz "https://github.com/watchexec/watchexec/releases/latest/download/watchexec-*-aarch64-unknown-linux-gnu.tar.xz" 2>/dev/null || true

# just (command runner)
curl --proto '=https' --tlsv1.2 -sSf https://just.systems/install.sh | bash -s -- --to /usr/local/bin

# ShellCheck
apt-get install -y shellcheck

echo "[06] Developer tools installed."
```

### Step 7: Database clients (scripts/07-db-clients.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[07] Installing database clients..."

# PostgreSQL client
apt-get install -y postgresql-client

# MySQL client
apt-get install -y mysql-client

# MongoDB shell (mongosh)
curl -fsSL https://www.mongodb.org/static/pgp/server-7.0.asc | \
  gpg --dearmor -o /usr/share/keyrings/mongodb-server-7.0.gpg
echo "deb [signed-by=/usr/share/keyrings/mongodb-server-7.0.gpg] https://repo.mongodb.org/apt/ubuntu noble/mongodb-org/7.0 multiverse" \
  > /etc/apt/sources.list.d/mongodb-org-7.0.list
apt-get update
apt-get install -y mongodb-mongosh

# Redis CLI
apt-get install -y redis-tools

# SQLite
apt-get install -y sqlite3

echo "[07] Database clients installed."
```

### Step 8: LSP servers (scripts/08-lsp-servers.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[08] Installing LSP servers..."

su - coder << 'CODER_LSP'
set -euo pipefail
eval "$(mise activate bash)"

# TypeScript / JavaScript
npm install -g typescript typescript-language-server

# Python
pip install --user pyright

# Ruby
gem install solargraph ruby-lsp --no-document

# Go
go install golang.org/x/tools/gopls@latest

# PHP
npm install -g intelephense

CODER_LSP

echo "[08] LSP servers installed."
```

### Step 9: Static analyzers and linters (add to scripts/08 or separate)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[08b] Installing linters and static analyzers..."

su - coder << 'CODER_LINT'
set -euo pipefail
eval "$(mise activate bash)"

# Ruby
gem install rubocop brakeman reek --no-document

# Python
pip install --user ruff bandit mypy

# JavaScript / TypeScript
npm install -g eslint @biomejs/biome

# Go
go install github.com/golangci/golangci-lint/cmd/golangci-lint@latest

# PHP
composer global require phpstan/phpstan friendsofphp/php-cs-fixer

# Multi-language
pip install --user semgrep

CODER_LINT

echo "[08b] Linters installed."
```

### Step 9: Finalize (scripts/09-finalize.sh)

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "[09] Finalizing image..."

# ── Lock down package manager for coder ──
# Ensure apt/dpkg are not executable by coder
chmod 700 /usr/bin/apt
chmod 700 /usr/bin/apt-get
chmod 700 /usr/bin/dpkg
chmod 700 /usr/bin/snap

# ── Remove Docker socket if present ──
rm -f /var/run/docker.sock

# ── Prevent Docker installation ──
cat > /etc/apt/preferences.d/no-docker << 'NODKR'
Package: docker*
Pin: release *
Pin-Priority: -1
NODKR

# ── Clean apt cache ──
apt-get autoremove -y
apt-get clean
rm -rf /var/lib/apt/lists/*

# ── Remove temp files ──
rm -rf /tmp/* /var/tmp/*

# ── Set final file permissions ──
chown -R coder:coder /home/coder
chmod 750 /home/coder

# ── Write image metadata ──
cat > /etc/aidev-image.json << IMGMETA
{
  "version": "$(date +%Y-%m-%d)",
  "built_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "ubuntu": "$(lsb_release -rs)",
  "arch": "$(uname -m)"
}
IMGMETA

echo "[09] Image finalized."
echo ""
echo "=== IMAGE BUILD COMPLETE ==="
```

---

---

### Step 10: Build and test locally

The Dockerfile and Makefile are fully defined in the "Dockerfile-as-source-of-truth system" section above. Here is the daily workflow:

```bash
cd aidev-image

# First build (10-20 min, downloads everything)
make build

# Run smoke tests (verifies every tool inside the container)
make test

# Drop into a shell as coder to explore
make shell

# Full SSH test (start container, add your key, connect)
make ssh-test
ssh -p 2222 coder@localhost

# Once inside, verify interactively:
claude --version          # Claude Code
codex --version           # Codex CLI
mise list                 # Show installed language versions
ruby --version            # Should be 3.4.9
python3 --version         # Should be 3.14.x
go version                # Latest stable
node --version            # LTS
php --version             # Latest stable
gh --version              # GitHub CLI
psql --version            # PostgreSQL client
rubocop --version         # Ruby linter
ruff --version            # Python linter

# Test security: these should all fail
sudo apt update           # → Permission denied
sudo su                   # → Permission denied
docker ps                 # → Command not found
apt-get install curl      # → Blocked

# Stop the test container
make ssh-stop
```

**Iterating on a single tool:** If you're only changing an AI tool version, Docker cache means only Stage 5+ rebuilds. A typical iteration cycle:

```bash
# Edit the manifest
vim image-manifest.yml    # Change claude_code version to "1.5.9"

# Rebuild (only AI tools stage and later rebuild — 2-3 min)
make build

# Verify
make test
```

### Step 12: Packer template (runs in GitHub Actions, not on your Mac)

This template lives in your repo at `packer/image.pkr.hcl`. You write it once. GitHub Actions runs it nightly after Docker tests pass. Packer spins up a temporary Hetzner VM, runs all the same scripts as the Dockerfile, snapshots the result, and destroys the build VM. Total cost per build: ~€0.01.

```hcl
# packer/image.pkr.hcl
# This runs ONLY in GitHub Actions (daily-build.yml and hotfix-build.yml).
# You do not need Packer installed on your Mac.

packer {
  required_plugins {
    hcloud = {
      source  = "github.com/hetznercloud/hcloud"
      version = "~> 1"
    }
  }
}

variable "hcloud_token" {
  type      = string
  sensitive = true
  default   = env("HCLOUD_TOKEN")   # Set via GitHub Actions secret
}

variable "image_version" {
  type    = string
  default = "dev"
}

# Build for ARM64 (Hetzner CAX instances — best price/performance)
source "hcloud" "arm64" {
  token       = var.hcloud_token
  image       = "ubuntu-24.04"
  server_type = "cax11"        # Smallest ARM instance (2 vCPU, 4GB)
  location    = "fsn1"         # Falkenstein, Germany
  ssh_username = "root"

  snapshot_name = "aidev-sandbox-arm64-${var.image_version}"
  snapshot_labels = {
    name    = "aidev-sandbox"
    arch    = "arm64"
    version = var.image_version
    built   = timestamp()
  }
}

# Optional: build for x86 too (uncomment when needed)
source "hcloud" "x86" {
  token       = var.hcloud_token
  image       = "ubuntu-24.04"
  server_type = "cx22"         # Smallest x86 instance (2 vCPU, 4GB)
  location    = "fsn1"
  ssh_username = "root"

  snapshot_name = "aidev-sandbox-x86-${var.image_version}"
  snapshot_labels = {
    name    = "aidev-sandbox"
    arch    = "x86"
    version = var.image_version
    built   = timestamp()
  }
}

build {
  sources = [
    "source.hcloud.arm64",
    # "source.hcloud.x86",    # Uncomment when you need x86 support
  ]

  # Upload manifest, scripts, and config
  provisioner "file" {
    source      = "../image-manifest.yml"
    destination = "/build/image-manifest.yml"
  }

  provisioner "file" {
    source      = "../scripts/"
    destination = "/build/scripts/"
  }

  provisioner "file" {
    source      = "../config/"
    destination = "/build/config/"
  }

  # Make scripts executable
  provisioner "shell" {
    inline = ["chmod +x /build/scripts/*.sh"]
  }

  # Run each script (same scripts as Dockerfile)
  provisioner "shell" {
    scripts = [
      "../scripts/01-system-base.sh",
      "../scripts/02-hardening.sh",
      "../scripts/03-user-setup.sh",
      "../scripts/04-languages.sh",
      "../scripts/05-ai-tools.sh",
      "../scripts/06-dev-tools.sh",
      "../scripts/07-db-clients.sh",
      "../scripts/08-lsp-servers.sh",
      "../scripts/09-finalize.sh",
    ]
  }

  # Cleanup
  provisioner "shell" {
    inline = [
      "rm -rf /build",
      "cloud-init clean --logs",
      "rm -rf /var/lib/cloud/instances/*",
    ]
  }
}
```

### Step 13: How snapshot builds happen (automated)

You do not run Packer manually. The GitHub Actions workflows handle this:

- **Nightly:** `daily-build.yml` runs at 02:00 UTC. Docker build → smoke test → Packer build → snapshot → changelog.
- **Hotfix:** `hotfix-build.yml` is triggered manually from the GitHub Actions UI when you need an emergency deploy.
- **PR:** `pr-test.yml` runs Docker build + smoke tests on every PR. No Packer (no snapshot created for PRs — just validation).

To inspect snapshots from your Mac (optional — you can also use the Hetzner web console):

```bash
# Only if you need CLI access to snapshots (install hcloud if not already)
brew install hcloud
export HCLOUD_TOKEN="your-token"

# List recent snapshots
hcloud image list --type snapshot --selector name=aidev-sandbox --sort created:desc

# Test a snapshot manually (rare — usually CI validates everything)
SNAPSHOT_ID=$(hcloud image list --type snapshot --selector name=aidev-sandbox -o json | jq -r '.[0].id')
hcloud server create --name test-sandbox --type cax11 --image $SNAPSHOT_ID --location fsn1 --ssh-key your-key-name
ssh coder@$(hcloud server ip test-sandbox)

# Clean up
hcloud server delete test-sandbox
```

---

## Part 3: Security hardening checklist

This is the full list of hardening measures applied by the scripts above, organized by category. Use this as an audit checklist.

### Kernel (sysctl)

- [x] IP forwarding disabled
- [x] Source routing disabled
- [x] ICMP redirects disabled
- [x] Martian packet logging enabled
- [x] Broadcast ICMP ignored
- [x] Bogus ICMP errors ignored
- [x] Reverse path filtering enabled
- [x] TCP SYN cookies enabled
- [x] IPv6 router advertisements disabled
- [x] dmesg restricted to root
- [x] Kernel pointer exposure restricted
- [x] ASLR enabled (full randomization)
- [x] ptrace restricted (no inter-process debugging)
- [x] Unprivileged user namespaces disabled
- [x] Unprivileged BPF disabled
- [x] BPF JIT hardening enabled
- [x] Kernel module loading disabled post-boot
- [x] Core dumps disabled for SUID
- [x] Symlink/hardlink protection enabled

### SSH

- [x] Root login disabled
- [x] Password authentication disabled
- [x] Empty passwords denied
- [x] Modern cipher suite only (chacha20, aes256-gcm)
- [x] Modern key exchange only (curve25519, sntrup761)
- [x] Ed25519 and RSA-SHA2 host keys only
- [x] Max 3 auth attempts
- [x] 30-second login grace time
- [x] 5-minute client alive interval
- [x] X11 forwarding disabled
- [x] Tunnel forwarding disabled
- [x] User environment disabled
- [x] Verbose logging
- [x] Only coder user allowed
- [x] Login banner displayed

### Firewall (nftables)

- [x] Default input policy: drop
- [x] Default forward policy: drop
- [x] Output policy: accept (outbound unrestricted)
- [x] SSH rate limited (10/minute burst 20)
- [x] ICMP rate limited (5/second)
- [x] Invalid packets dropped
- [x] Loopback allowed
- [x] Established/related connections tracked
- [x] Dropped packets logged

### User isolation

- [x] coder user has no sudo access
- [x] sudo/su/pkexec binaries restricted to root (chmod 750)
- [x] apt/apt-get/dpkg restricted to root (chmod 700)
- [x] Docker socket removed and Docker package pinned to never install
- [x] snap restricted to root
- [x] Process limits set (nproc 4096, nofile 65536)
- [x] Core dumps disabled for coder
- [x] Umask set to 027

### Filesystem

- [x] /tmp mounted noexec, nosuid, nodev
- [x] /dev/shm mounted noexec, nosuid, nodev
- [x] Unused filesystems disabled (cramfs, freevxfs, hfs, hfsplus, jffs2, udf)
- [x] Unused network protocols disabled (dccp, sctp, rds, tipc)
- [x] USB storage disabled
- [x] Critical file permissions enforced (passwd, shadow, group, gshadow)

### Audit

- [x] auditd enabled and running
- [x] Time change monitoring
- [x] Identity change monitoring (passwd, shadow, group)
- [x] Network config change monitoring
- [x] Login/logout event monitoring
- [x] Session tracking
- [x] sudo usage monitoring
- [x] SSH config change monitoring
- [x] Kernel module load monitoring
- [x] Audit config immutable (requires reboot)

### Services

- [x] Unnecessary services disabled (avahi, cups, rpcbind, snapd, ModemManager)
- [x] Unnecessary packages removed (telnet, rsh)
- [x] fail2ban enabled (3 attempts, 1 hour ban)
- [x] AppArmor enabled
- [x] Unattended security upgrades enabled

---

## Part 4: Daily image update workflow

The daily build pipeline is fully automated via GitHub Actions (defined in `.github/workflows/daily-build.yml` — see the CI pipeline section above). Here is what happens every day:

1. **02:00 UTC** — GitHub Actions triggers on schedule.
2. `make build` runs: Docker resolves `latest` versions from npm/pip/mise registries at build time. Only stages with changed inputs rebuild (cache-friendly multi-stage).
3. `make test` runs: smoke-test.sh verifies every tool inside the container.
4. If green → `make packer-build` creates a new Hetzner snapshot tagged with today's date.
5. If red → GitHub Actions sends a Slack/email alert. Yesterday's snapshot remains as "latest."
6. `make changelog` generates a diff of what changed in the manifest.

**Key design decision:** Most tools in `image-manifest.yml` are pinned to `latest`. This means the daily Docker build automatically picks up new versions without any human action. The manifest is only manually edited when you need to pin a broken tool to a specific version or add/remove a tool entirely.

**Rollback** is a one-command operation:

```bash
# List recent snapshots
hcloud image list --type snapshot --selector name=aidev-sandbox --sort created:desc

# Point "latest" tag to yesterday's snapshot
hcloud image add-label <snapshot-id> latest=true
hcloud image remove-label <previous-latest-id> latest
```

The same scripts run in both Docker (for fast local iteration) and Packer (for production snapshots). One source of truth (the Dockerfile + manifest), two build targets.

---

## Architecture decision summary

| Decision | Choice | Rationale |
|---|---|---|
| Source of truth | Dockerfile + image-manifest.yml | One file defines what's installed, one file defines versions. Everything flows from these two. |
| Delivery format | VM snapshot (not container) | Kernel-level isolation, real machine UX, systemd support |
| Build tool | Docker (local) + Packer (GitHub Actions only) | Docker for fast local iteration. Packer runs exclusively in CI — never on your Mac. Same scripts, same manifest. |
| Version management | image-manifest.yml (YAML) | Human-readable, diff-friendly, parseable by scripts. `latest` for auto-updates, specific versions for pins. |
| Build caching | Multi-stage Dockerfile | Stages ordered by change frequency. AI tools (daily changes) are late stages. OS base (rare changes) is early. Typical daily rebuild: 2-3 min. |
| CI pipeline | GitHub Actions (3 workflows) | daily-build.yml (nightly snapshot), pr-test.yml (merge gate), hotfix-build.yml (emergency). Packer + hcloud are installed in CI runners, not on your Mac. |
| Local dev | OrbStack (ARM64) + Makefile | `make build`, `make test`, `make shell`. No Packer, no hcloud needed locally. |
| Cloud | Hetzner ARM (CAX), OVHcloud backup | Best price/performance. Packer templates for both providers. |
| Hardening standard | CIS Level 1 for Ubuntu 24.04 | Industry standard, automated via scripts |
| Version manager | mise | Single tool for all languages, per-project overrides |
| Firewall | nftables | Default on Ubuntu 24.04, replaces iptables |
| Audit | auditd | CIS-required, lightweight, immutable rules |
| SSH protection | fail2ban + modern ciphers | Defense in depth |
