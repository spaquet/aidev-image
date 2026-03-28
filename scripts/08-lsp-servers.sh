#!/usr/bin/env bash
set -euo pipefail

echo "[08] Installing LSP servers..."

su - coder -s /bin/bash << 'CODER_LSP'
set -euo pipefail
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"
hash -r
eval "$(mise activate bash)"
hash -r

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