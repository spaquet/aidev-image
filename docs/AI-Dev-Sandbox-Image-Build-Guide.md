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

See `image-manifest.yml` in the repo root for the full manifest structure. It specifies versions for:
- Languages (Go, Node, Ruby, Python, PHP) with `mise` version management
- AI tools (Claude Code, Codex, Aider, Gemini)
- Dev tools (GitHub CLI, fzf, ripgrep, Neovim, etc.)
- Linters (per-language and multi-language)
- LSP servers (TypeScript, Python, Ruby, Go, PHP)
- Database clients (PostgreSQL, MySQL, MongoDB, Redis, SQLite)

### parse-manifest.sh — how scripts read the manifest

Scripts should not hardcode versions. Instead, they source `scripts/parse-manifest.sh`, which reads `image-manifest.yml` and exports environment variables (e.g., `$LANG_GO_VERSION`, `$LANG_RUBY_DEFAULT`, `$AI_CLAUDE_CODE_PACKAGE`).

See `scripts/parse-manifest.sh` for the full implementation.

### The Dockerfile — source of truth

See `Dockerfile` at the repo root. It uses a 7-stage build to optimize Docker layer caching:

1. **base** — Copy manifest and scripts
2. **system** → **hardened** → **user-setup** → **languages** → **ai-tools** → **dev-tools** → **final**

Each stage is cached independently. Changes to `image-manifest.yml` only invalidate affected stages:
- Edit a Python version → Rebuilds from **languages** stage onward
- Edit an AI tool version → Rebuilds from **ai-tools** stage onward
- A typical daily rebuild that only touches Claude Code takes 2–3 minutes instead of 15–20.

The manifest is COPYed before scripts so Docker can cache stages that don't depend on version changes. Every script sources `parse-manifest.sh` to read versions at runtime.

### How scripts use the manifest (updated pattern)

Every install script now begins by sourcing the manifest parser. For example, `scripts/04-languages.sh` sources `parse-manifest.sh` to read `$LANG_GO_VERSION`, `$LANG_RUBY_VERSIONS`, etc., then installs language runtimes via `mise`.

See `scripts/04-languages.sh` and `scripts/05-ai-tools.sh` for the full implementations. Both follow the same pattern: source the manifest parser, then use exported variables to drive the installation.

### Makefile — the developer interface

See `Makefile` at the repo root. Key targets:

- `make build` — Build the Docker image (tags: `aidev-sandbox:YYYY-MM-DD` and `aidev-sandbox:latest`)
- `make test` — Build + run smoke tests
- `make shell` — Build + drop into a coder shell (zsh)
- `make ssh-test` — Build + start SSH server + show connection instructions
- `make versions` — Show all installed tool versions
- `make diff` — Show what changed in the manifest since last commit
- `make packer-build` — ⚠️ Emergency only: build a Hetzner snapshot locally

### smoke-test.sh — the gate

See `test/smoke-test.sh`. This script runs inside the Docker container (and later inside the VM) to verify every tool works. If any check fails, the build fails.

- Languages (Go, Node, Ruby, Python, PHP via mise)
- AI tools (Claude Code, Codex, Aider)
- Dev tools (git, gh CLI, lazygit, tmux, Neovim, fzf, ripgrep, bat, etc.)
- Linters (rubocop, ruff, eslint, golangci-lint, semgrep, shellcheck)
- LSP servers (TypeScript, Python, Ruby, Go, PHP)
- Database clients (psql, mysql, mongosh, redis-cli, sqlite3)
- Security hardening (verify sudo and apt-get are denied for coder user)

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

#### .github/workflows/ — CI Pipelines

See `.github/workflows/` for the full implementations:

- **daily-build.yml**: Main production pipeline. Runs every night at 02:00 UTC (also on-demand via `workflow_dispatch`). Builds Docker image, runs smoke tests, builds Hetzner snapshot, updates CHANGELOG, notifies Slack on failure.

- **pr-test.yml**: Triggered on every PR that touches Dockerfile, image-manifest.yml, scripts, config, test, or Makefile. Must pass before merge. Verifies Docker build, smoke tests, manifest parsing, and security hardening.

- **hotfix-build.yml**: Manual trigger for emergency rebuilds. Use this to pin a broken tool version and deploy immediately without waiting for the nightly build. Accepts a reason input, builds without cache, runs tests, and deploys to Hetzner with Slack notification.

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

See `scripts/01-system-base.sh`.

### Step 2: Security hardening (scripts/02-hardening.sh)

This is the most critical script. It implements CIS Benchmark Level 1 for Ubuntu 24.04 Server, plus additional hardening specific to our use case.

See `scripts/02-hardening.sh`.
### Step 3: User setup (scripts/03-user-setup.sh)

See `scripts/03-user-setup.sh`.
### Step 4: Language runtimes (scripts/04-languages.sh)

See `scripts/04-languages.sh`.
### Step 5: AI tools (scripts/05-ai-tools.sh)

See `scripts/05-ai-tools.sh`.
### Step 6: Dev tools (scripts/06-dev-tools.sh)

See `scripts/06-dev-tools.sh`.
### Step 7: Database clients (scripts/07-db-clients.sh)

See `scripts/07-db-clients.sh`.
### Step 8: LSP servers (scripts/08-lsp-servers.sh)

See `scripts/08-lsp-servers.sh`.
### Step 9: Static analyzers and linters (add to scripts/08 or separate)

See the linters configuration in the build system.
### Step 9: Finalize (scripts/09-finalize.sh)

See `scripts/09-finalize.sh`.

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

# Note: SSH host keys are regenerated with each fresh build.
# If you see a "REMOTE HOST IDENTIFICATION HAS CHANGED" warning,
# clean up the old key from known_hosts and reconnect:
ssh-keygen -R "[localhost]:2222"
ssh -p 2222 coder@localhost

# For development, you can skip host key verification:
ssh -o StrictHostKeyChecking=no -p 2222 coder@localhost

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

See `packer/image.pkr.hcl`.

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

---

## Troubleshooting

### SSH host key verification errors when rebuilding

**Problem:** After running `make build-no-cache` or rebuilding the image, SSH connections fail with:
```
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
```

**Root cause:** Fresh builds generate new SSH host keys. SSH clients cache host keys for security. When you rebuild the image, the host key changes, triggering the warning.

**Solution (development):** Remove the old key from your `~/.ssh/known_hosts`:

```bash
ssh-keygen -R "[localhost]:2222"
ssh -p 2222 coder@localhost
```

**Solution (skip verification during development):** If you rebuild frequently during development, use:

```bash
ssh -o StrictHostKeyChecking=no -p 2222 coder@localhost
```

**Note:** This is expected behavior. Host keys are generated fresh in the Dockerfile. Production VMs created from snapshots will have stable keys that don't change on rebuild (since you don't rebuild production VMs — you create new ones from snapshots).
