#!/usr/bin/env bash
set -euo pipefail

echo "[05] Installing AI coding CLI agents..."

# ── Read versions from manifest ──
source /build/scripts/parse-manifest.sh

su - coder -s /bin/bash << CODER_AI
set -euo pipefail
export PATH="\$HOME/.local/share/mise/shims:\$HOME/.local/bin:\$PATH"
hash -r
eval "\$(mise activate bash)"
hash -r

# Claude Code
npm install -g ${AI_CLAUDE_CODE_PACKAGE}@${AI_CLAUDE_CODE_VERSION}

# Codex
npm install -g ${AI_CODEX_PACKAGE}@${AI_CODEX_VERSION}

# Aider (optional — skip if dependencies conflict)
if [ "${AI_AIDER_OPTIONAL}" = "true" ]; then
  uv pip install --system --upgrade pip setuptools wheel
  if uv pip install --system ${AI_AIDER_PACKAGE} 2>&1; then
    echo "✓ Aider installed"
  else
    echo "⚠ Aider installation failed (optional)"
  fi
else
  uv pip install --system --upgrade pip setuptools wheel
  uv pip install --system ${AI_AIDER_PACKAGE}
fi

# Gemini CLI (optional — don't fail build if unavailable)
if [ "${AI_GEMINI_OPTIONAL}" = "true" ]; then
  npm install -g ${AI_GEMINI_PACKAGE} 2>/dev/null || echo "[05] Gemini CLI not available, skipping (optional)"
else
  npm install -g ${AI_GEMINI_PACKAGE}
fi

# OpenCode (optional — curl installer)
if [ "${AI_OPENCODE_OPTIONAL}" = "true" ]; then
  curl -fsSL https://opencode.ai/install | bash 2>/dev/null || echo "[05] OpenCode not available, skipping (optional)"
else
  curl -fsSL https://opencode.ai/install | bash
fi

CODER_AI

echo "[05] AI tools installed."