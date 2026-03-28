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
  pip install --user --upgrade pip setuptools wheel
  pip install --user ${AI_AIDER_PACKAGE} 2>/dev/null || echo "[05] Aider not available, skipping (optional)"
else
  pip install --user --upgrade pip setuptools wheel
  pip install --user ${AI_AIDER_PACKAGE}
fi

# Gemini CLI (optional — don't fail build if unavailable)
if [ "${AI_GEMINI_OPTIONAL}" = "true" ]; then
  npm install -g ${AI_GEMINI_PACKAGE} 2>/dev/null || echo "[05] Gemini CLI not available, skipping (optional)"
else
  npm install -g ${AI_GEMINI_PACKAGE}
fi

CODER_AI

echo "[05] AI tools installed."