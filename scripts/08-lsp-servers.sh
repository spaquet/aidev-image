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