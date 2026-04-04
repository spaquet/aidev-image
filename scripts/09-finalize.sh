#!/usr/bin/env bash
set -euo pipefail

echo "[08b] Installing linters and static analyzers..."

su - coder -s /bin/bash << 'CODER_LINT'
set -euo pipefail
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"
hash -r
eval "$(mise activate bash)"
hash -r

# Ruby
gem install rubocop brakeman reek --no-document

# Python
uv pip install --system ruff bandit mypy

# JavaScript / TypeScript
npm install -g eslint @biomejs/biome

# Go
go install github.com/golangci/golangci-lint/cmd/golangci-lint@latest

# PHP (only if composer is available)
if command -v composer &> /dev/null; then
  composer global require phpstan/phpstan friendsofphp/php-cs-fixer
else
  echo "⚠ PHP linters skipped (PHP/composer not installed)"
fi

# Multi-language
uv pip install --system semgrep

CODER_LINT

echo "[08b] Linters installed."