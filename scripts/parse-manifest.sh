#!/usr/bin/env bash
# scripts/parse-manifest.sh — parses image-manifest.yml into env vars
# Requires: yq (installed in 01-system-base.sh)
#
# Usage in other scripts:
#   source /build/scripts/parse-manifest.sh
#   echo $LANG_GO_VERSION        # → "latest"
#   echo $LANG_RUBY_DEFAULT      # → "3.4.9"
#   echo $AI_CLAUDE_CODE_PACKAGE # → "@anthropic-ai/claude-code"

set -euo pipefail

MANIFEST="/build/image-manifest.yml"

if [ ! -f "$MANIFEST" ]; then
  echo "ERROR: image-manifest.yml not found at $MANIFEST"
  exit 1
fi

# Languages
export LANG_GO_VERSION=$(yq '.languages.go.version' "$MANIFEST")
export LANG_NODE_VERSION=$(yq '.languages.node.version' "$MANIFEST")
export LANG_RUBY_VERSIONS=$(yq '.languages.ruby.versions | join(" ")' "$MANIFEST")
export LANG_RUBY_DEFAULT=$(yq '.languages.ruby.default' "$MANIFEST")
export LANG_RAILS_VERSION=$(yq '.languages.ruby.gems.rails' "$MANIFEST")
export LANG_PYTHON_VERSIONS=$(yq '.languages.python.versions | join(" ")' "$MANIFEST")
export LANG_PYTHON_DEFAULT=$(yq '.languages.python.default' "$MANIFEST")
export LANG_PHP_VERSION=$(yq '.languages.php.version' "$MANIFEST")

# AI tools
export AI_CLAUDE_CODE_PACKAGE=$(yq '.ai_tools.claude_code.package' "$MANIFEST")
export AI_CLAUDE_CODE_VERSION=$(yq '.ai_tools.claude_code.version' "$MANIFEST")
export AI_CODEX_PACKAGE=$(yq '.ai_tools.codex.package' "$MANIFEST")
export AI_CODEX_VERSION=$(yq '.ai_tools.codex.version' "$MANIFEST")
export AI_AIDER_PACKAGE=$(yq '.ai_tools.aider.package' "$MANIFEST")
export AI_AIDER_VERSION=$(yq '.ai_tools.aider.version' "$MANIFEST")
export AI_AIDER_OPTIONAL=$(yq '.ai_tools.aider.optional // false' "$MANIFEST")
export AI_GEMINI_PACKAGE=$(yq '.ai_tools.gemini_cli.package // ""' "$MANIFEST")
export AI_GEMINI_OPTIONAL=$(yq '.ai_tools.gemini_cli.optional // false' "$MANIFEST")
export AI_OPENCODE_OPTIONAL=$(yq '.ai_tools.opencode.optional // false' "$MANIFEST")

echo "[manifest] Parsed image-manifest.yml successfully"