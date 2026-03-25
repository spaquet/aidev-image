#!/usr/bin/env bash
set -euo pipefail

PASS=0
FAIL=0
ERRORS=""

check() {
  local name="$1"
  shift
  if su - coder -c "$*" > /dev/null 2>&1; then
    echo "  ✓ $name"
    PASS=$((PASS + 1))
  else
    echo "  ✗ $name"
    FAIL=$((FAIL + 1))
    ERRORS="$ERRORS\n  - $name: $*"
  fi
}

echo "═══ AI Dev Sandbox — Smoke Test ═══"
echo ""

echo "Languages:"
check "go"          "go version"
check "node"        "node --version"
check "npm"         "npm --version"
check "ruby-3.4"    "mise exec ruby@3.4.9 -- ruby --version"
check "ruby-4.0"    "mise exec ruby@4.0.2 -- ruby --version"
check "rails"       "mise exec ruby@3.4.9 -- rails --version"
check "python-3.14" "mise exec python@3.14 -- python3 --version"
check "python-3.13" "mise exec python@3.13 -- python3 --version"
check "php"         "php --version"
check "composer"    "composer --version"

echo ""
echo "AI tools:"
check "claude-code" "claude --version 2>&1 || claude-code --version 2>&1"
check "codex"       "codex --version 2>&1 || codex-cli --version 2>&1"
check "aider"       "aider --version"

echo ""
echo "Dev tools:"
check "git"         "git --version"
check "gh"          "gh --version"
check "lazygit"     "lazygit --version"
check "tmux"        "tmux -V"
check "nvim"        "nvim --version | head -1"
check "fzf"         "fzf --version"
check "rg"          "rg --version"
check "fd"          "fd --version"
check "bat"         "bat --version"
check "jq"          "jq --version"
check "just"        "just --version"
check "delta"       "delta --version"
check "httpie"      "http --version"
check "direnv"      "direnv version"

echo ""
echo "Linters:"
check "rubocop"     "rubocop --version"
check "brakeman"    "brakeman --version"
check "ruff"        "ruff --version"
check "eslint"      "eslint --version"
check "golangci"    "golangci-lint --version"
check "semgrep"     "semgrep --version"
check "shellcheck"  "shellcheck --version"

echo ""
echo "LSP servers:"
check "ts-lsp"      "typescript-language-server --version"
check "pyright"     "pyright --version"
check "gopls"       "gopls version"
check "solargraph"  "solargraph --version"

echo ""
echo "DB clients:"
check "psql"        "psql --version"
check "mysql"       "mysql --version 2>&1"
check "mongosh"     "mongosh --version"
check "redis-cli"   "redis-cli --version"
check "sqlite3"     "sqlite3 --version"

echo ""
echo "Security (should all fail for coder):"
if su - coder -c "sudo echo test" > /dev/null 2>&1; then
  echo "  ✗ sudo should be denied"
  FAIL=$((FAIL + 1))
else
  echo "  ✓ sudo denied"
  PASS=$((PASS + 1))
fi

if su - coder -c "apt-get update" > /dev/null 2>&1; then
  echo "  ✗ apt-get should be denied"
  FAIL=$((FAIL + 1))
else
  echo "  ✓ apt-get denied"
  PASS=$((PASS + 1))
fi

echo ""
echo "═══════════════════════════════════"
echo "  Results: $PASS passed, $FAIL failed"
echo "═══════════════════════════════════"

if [ $FAIL -gt 0 ]; then
  echo ""
  echo "Failed checks:$ERRORS"
  exit 1
fi