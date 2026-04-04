#!/usr/bin/env bash
set -euo pipefail

echo "[03] Setting up coder user..."

# ── Create coder user ──
useradd -m -s /bin/zsh -G users coder

# ── Explicitly deny sudo ──
# Do NOT add coder to sudo group
# Remove sudo binary access for non-root
[ -f /usr/bin/sudo ] && chmod 750 /usr/bin/sudo
[ -f /usr/bin/su ] && chmod 750 /usr/bin/su
[ -f /usr/bin/pkexec ] && chmod 750 /usr/bin/pkexec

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

# ── Install Spaceship Prompt theme ──
git clone https://github.com/spaceship-prompt/spaceship-prompt.git /home/coder/.oh-my-zsh/custom/themes/spaceship-prompt --depth=1
ln -s /home/coder/.oh-my-zsh/custom/themes/spaceship-prompt/spaceship.zsh-theme /home/coder/.oh-my-zsh/custom/themes/spaceship.zsh-theme
chown -R coder:coder /home/coder/.oh-my-zsh/custom/themes/spaceship-prompt

# ── Install Spaceship plugins: zsh-autosuggestions and zsh-syntax-highlighting ──
git clone https://github.com/zsh-users/zsh-autosuggestions /home/coder/.oh-my-zsh/custom/plugins/zsh-autosuggestions --depth=1
git clone https://github.com/zsh-users/zsh-syntax-highlighting /home/coder/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting --depth=1
chown -R coder:coder /home/coder/.oh-my-zsh/custom/plugins

# ── Configure zsh for coder ──
cat > /home/coder/.zshrc << 'ZSHRC'
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="spaceship"

# Plugins
plugins=(
  git
  mise
  zsh-autosuggestions
  zsh-syntax-highlighting
)
source $ZSH/oh-my-zsh.sh

# mise activation (for language runtime detection)
eval "$(mise activate zsh)"

# ── Spaceship Prompt Configuration ──
# Show relevant sections: dir, git, language runtimes, exec time
SPACESHIP_PROMPT_ORDER=(
  time
  dir
  git
  nodejs
  ruby
  python
  golang
  exec_time
  line_sep
  char
)

# Hide time by default (can be toggled)
SPACESHIP_TIME_SHOW=false

# Show git branch and status
SPACESHIP_GIT_SHOW=true

# Language version detection
SPACESHIP_NODEJS_SHOW=true
SPACESHIP_RUBY_SHOW=true
SPACESHIP_PYTHON_SHOW=true
SPACESHIP_GOLANG_SHOW=true

# Execution time threshold (show only if > 1 second)
SPACESHIP_EXEC_TIME_SHOW=true
SPACESHIP_EXEC_TIME_MS_THRESHOLD=1000

# Performance: disable animation/async for faster prompt
SPACESHIP_PROMPT_ASYNC=true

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

# ZSH options for performance
DISABLE_AUTO_UPDATE=true
HISTSIZE=100000
SAVEHIST=100000
ZSHRC
chown coder:coder /home/coder/.zshrc

# ── Create standard directories ──
su - coder -c "mkdir -p ~/.config ~/.local/bin ~/.ssh ~/.docs"
chmod 700 /home/coder/.ssh

# ── SSH authorized_keys placeholder ──
touch /home/coder/.ssh/authorized_keys
chmod 600 /home/coder/.ssh/authorized_keys
chown -R coder:coder /home/coder/.ssh

echo "[03] User setup complete."