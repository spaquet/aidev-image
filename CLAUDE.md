# AI Dev Sandbox Image — Claude Code Guide

## Project Overview
This is a golden Docker image for AI-powered development. It builds a complete dev environment with multiple languages (Go, Node, Ruby, Python, PHP), AI tools (Claude Code, Aider, etc.), security hardening, and LSP servers. The image is versioned daily and deployable to Hetzner or OVHcloud (backup option, Hetzner is our number one) via Packer.

**Key principle**: Everything must be configured in `image-manifest.yml`. The Dockerfile is the implementation detail.

## Build & Test Workflow

### Local Development
```bash
make build              # Build image with current date version
make build-no-cache    # Force full rebuild (no Docker cache)
make test              # Build + run smoke-test.sh
make shell             # Build + drop into coder shell (zsh)
make shell-root        # Build + drop into root shell (debugging)
make versions          # Show all tool versions installed
```

### Image Versioning
- Image versions are `YYYY-MM-DD` (from `date +%Y-%m-%d` at build time)
- Tags: `aidev-sandbox:YYYY-MM-DD` and `aidev-sandbox:latest`
- Build args: `IMAGE_VERSION` and `BUILD_DATE`

### Testing
- Smoke tests: `test/smoke-test.sh` (run in container, exit non-zero on failure)
- Security audit: `test/security-audit.sh` (verify hardening)
- SSH test: `make ssh-test` then `ssh -p 2222 coder@localhost`

## Code Style & Conventions

### Dockerfile
- Multi-stage build: `base` → `system` → `hardened` → `user-setup` → `languages` → `ai-tools` → `dev-tools` → `lsp-servers`
- Each stage has clear comments explaining when it changes (cache impact)
- Scripts copied and made executable early for cache efficiency
- Never run `apt update` in multiple stages; consolidate to `01-system-base.sh`

### Shell Scripts (`scripts/*.sh`)
- Numbered prefix: `01-system-base.sh`, `02-hardening.sh`, etc. (execution order)
- Run with `set -euo pipefail` at top
- Always check `image-manifest.yml` for versions; parse with `yq` if needed
- Output: `echo "✓ Tool installed"` for human readability in logs
- Store final state in `/build/image-manifest.yml` for debugging

### Manifest (`image-manifest.yml`)
- YAML single source of truth for all tool versions
- Use `version: "latest"` for tools that `mise` can resolve (Go, Node, Python)
- Use specific versions for everything else (e.g., `"24.04"` for Ubuntu)
- `optional: true` for tools that can fail during build (e.g., Gemini CLI)
- Don't hardcode versions in scripts; always read from manifest

## Project Structure
- `Dockerfile`: multi-stage build (DO NOT hardcode versions here)
- `image-manifest.yml`: versions for all tools (edit here, not Dockerfile)
- `scripts/`: numbered shell scripts (01 to 08+)
- `config/`: security config files (sshd_config, nftables.conf, audit rules, etc.)
- `test/`: test scripts (smoke-test.sh, security-audit.sh)
- `packer/`: Hetzner/OVHcloud snapshot templates (CI/CD only; emergency-only locally)
- `docs/`: PRD and build guide

## Important Non-Obvious Behaviors

### mise (version manager)
- Installed in `04-languages.sh` via curl + tar
- Manages Go, Node, Ruby, Python via `.python-version`, `.ruby-version`, etc.
- `mise activate bash` and `mise activate zsh` load it in shells
- Resolves `"latest"` and `"lts"` at build time (frozen in image)

### Security Hardening
- `/etc/sysctl.d/99-hardening.conf`: kernel tuning (CIS benchmark)
- `/etc/security/limits.d/limits-coder.conf`: resource limits
- `/etc/ssh/sshd_config`: disabled root login, pubkey-only auth
- `/etc/audit/rules.d/audit.rules`: auditd logging
- `/etc/nftables.conf`: firewall rules
- Coder user: non-root, passwordless sudo, home in `/home/coder`

### AI Tools
- Claude Code: installed via npm (`@anthropic-ai/claude-code`)
- All AI tools log to `/home/coder/.local/log/` or similar (check install script)
- Tools configured via environment variables (check manifest for optional ones)

### LSP Servers
- Installed for TypeScript, Python, Ruby, Go, PHP
- Configured for editor use (Neovim, VS Code, etc.)
- Troubleshooting: check `scripts/08-lsp-servers.sh` for install method

## Common Workflows

### Add a New Tool to the Image
1. Edit `image-manifest.yml` under appropriate section
2. Update the relevant script in `scripts/` to install from manifest
3. Run `make build && make test`
4. Commit both manifest and script changes

### Debug a Failed Build
```bash
make build-no-cache                    # Rebuild from scratch
docker run --rm -it IMAGE_NAME:latest /bin/bash  # Inspect the image
# Inside container:
yq eval '.languages' /build/image-manifest.yml   # Check manifest parsing
which go && go version                            # Check tool install
```

### Push to Production (Hetzner/OVHcloud)
- Production builds run in GitHub Actions (not locally)
- Emergency override: `make packer-build` (requires Packer, Hetzner token)
- Always test locally with `make test` before pushing

## Testing Strategy
- Prefer smoke tests over unit tests (verify tools work end-to-end)
- Security audit should check CIS benchmark compliance
- After major changes, run `make ssh-test` to verify SSH works (full UX)

## Git Workflow
- Commit changes to `image-manifest.yml` and scripts together
- PR title: "Add X tool" or "Update Y to version Z" or "Security hardening: ..."
- CHANGELOG.md: add brief entry under `[Unreleased]` before merging

## References
- CIS Benchmark: https://www.cisecurity.org/benchmark/ubuntu_linux/
- mise docs: https://mise.jdx.dev/
- Packer docs: https://www.packer.io/docs
