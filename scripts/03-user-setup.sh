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