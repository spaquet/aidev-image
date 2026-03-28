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
snap install yq 2>/dev/null || python3 -m pip install yq --break-system-packages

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
python3 -m pip install pre-commit --break-system-packages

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