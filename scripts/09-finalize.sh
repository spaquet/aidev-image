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