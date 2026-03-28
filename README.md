# AI Dev Sandbox Image

A golden Docker image for AI-powered development environments. Includes multiple programming languages (Go, Node, Ruby, Python, PHP), AI development tools (Claude Code, Aider), security hardening, and language servers—all versioned daily and deployable to Hetzner or OVHcloud.

## Quick Start

### Build and Test
```bash
make build              # Build image with today's date as version
make test               # Build + run smoke tests
make shell              # Build + drop into coder shell
make versions           # Show all installed tool versions
```

### SSH Access (Testing)
```bash
make build
make ssh-test           # Starts container with SSH on port 2222
ssh -p 2222 coder@localhost
```

## Project Structure

```
.
├── Dockerfile                      # Multi-stage build (base → hardened → user-setup → languages → ai-tools → dev-tools → lsp-servers)
├── image-manifest.yml              # Single source of truth for all tool versions
├── Makefile                        # Build orchestration
├── scripts/                        # Numbered installation scripts (01-system-base.sh, 02-hardening.sh, etc.)
├── config/                         # Security configuration (sshd_config, nftables.conf, audit rules)
├── test/                          # Test scripts (smoke-test.sh, security-audit.sh)
├── packer/                        # Cloud deployment templates (Hetzner, OVHcloud)
└── docs/                          # Project documentation and PRD
```

## Key Concepts

### Image Versioning
- Versions follow `YYYY-MM-DD` format (set at build time)
- Tags: `aidev-sandbox:YYYY-MM-DD` and `aidev-sandbox:latest`
- Build arguments: `IMAGE_VERSION` and `BUILD_DATE`

### Configuration
All tool versions and optional features are defined in `image-manifest.yml`. The Dockerfile implements this manifest; **never hardcode versions in the Dockerfile**.

### Version Management
[mise](https://mise.jdx.dev/) manages runtime versions for Go, Node, Ruby, Python. Version files (`.python-version`, `.ruby-version`, etc.) freeze versions at build time.

### Security Hardening
- CIS Ubuntu Linux Benchmark compliance
- SSH hardened: root login disabled, pubkey-only auth
- Kernel hardening via `/etc/sysctl.d/`
- Firewall rules: nftables
- Audit logging: auditd rules
- Resource limits for coder user

### User Setup
- `coder` user (non-root, passwordless sudo)
- Home directory: `/home/coder`
- AI tools log to `/home/coder/.local/log/`

## Development Workflow

### Add a New Tool
1. Edit `image-manifest.yml` (add version under appropriate section)
2. Update the corresponding script in `scripts/` to install from the manifest
3. Run `make build && make test`
4. Commit both manifest and script changes

### Debug a Failed Build
```bash
make build-no-cache                 # Rebuild without Docker cache
docker run --rm -it aidev-sandbox:latest bash
# Inside container:
yq eval '.languages' /build/image-manifest.yml
which go && go version
```

### Inspect Smoke Tests
Edit `test/smoke-test.sh` to add end-to-end checks. Tests run inside the container after build and must exit non-zero on failure.

## Testing

### Smoke Tests
```bash
make test               # Runs test/smoke-test.sh inside the container
```

### Security Audit
```bash
make build
docker run --rm aidev-sandbox:latest /bin/bash -c "bash test/security-audit.sh"
```

### SSH Testing
```bash
make ssh-test           # Starts container with SSH; verify with ssh -p 2222 coder@localhost
```

## Deployment

### Local Development
Use `make build`, `make shell`, and `make test` for iteration.

### Production (Hetzner/OVHcloud)
- **GitHub Actions** runs production builds automatically
- **Emergency override** (local): `make packer-build` (requires Packer + API token)
- Always run `make test` locally before pushing to production

## Make Targets

| Target | Description |
|--------|-------------|
| `make build` | Build image with today's date version |
| `make build-no-cache` | Rebuild without Docker cache |
| `make test` | Build + run smoke tests |
| `make shell` | Build + interactive coder shell |
| `make shell-root` | Build + interactive root shell (debugging) |
| `make versions` | Display all installed tool versions |
| `make ssh-test` | Build + start SSH server (port 2222) |
| `make packer-build` | Deploy to cloud (Hetzner/OVHcloud) |

## Files to Know

- **`image-manifest.yml`**: Version specs for Go, Node, Ruby, Python, PHP, AI tools, LSP servers, and optional tools
- **`scripts/01-system-base.sh`**: System dependencies and package updates
- **`scripts/02-hardening.sh`**: Security hardening configuration
- **`scripts/04-languages.sh`**: Language runtime installation (Go, Node, Ruby, Python, PHP)
- **`scripts/05-ai-tools.sh`**: Claude Code, Aider, and related AI tools
- **`scripts/06-dev-tools.sh`**: Utility tools and dev utilities
- **`scripts/07-lsp-servers.sh`**: Language server protocol servers
- **`test/smoke-test.sh`**: End-to-end test suite
- **`test/security-audit.sh`**: CIS benchmark compliance checks

## Guidelines

### Shell Scripts
- Use `set -euo pipefail` at the top
- Always read versions from `image-manifest.yml` (parse with `yq`)
- Output status with `echo "✓ Tool installed"`
- Numbered prefixes enforce execution order

### Dockerfile
- Multi-stage build for efficiency
- Never hardcode versions (read from manifest)
- Copy scripts early for Docker cache optimization
- Consolidate `apt update` to one script to minimize layers

### Testing
- Prefer smoke tests over unit tests (verify tools work end-to-end)
- Security audit checks CIS benchmark compliance
- SSH test verifies the complete user experience

## References

- [mise documentation](https://mise.jdx.dev/) – version manager
- [CIS Ubuntu Linux Benchmark](https://www.cisecurity.org/benchmark/ubuntu_linux/) – hardening guide
- [Packer documentation](https://www.packer.io/docs) – cloud deployment
- [CLAUDE.md](CLAUDE.md) – detailed project instructions and conventions

## License

See LICENSE file.
