#!/usr/bin/env bash
set -euo pipefail

echo "[05] Installing AI coding CLI agents..."

# ── Read versions from manifest ──
source /build/scripts/parse-manifest.sh

su - coder << CODER_AI
set -euo pipefail
eval "\$(mise activate bash)"

# Claude Code
npm install -g ${AI_CLAUDE_CODE_PACKAGE}@${AI_CLAUDE_CODE_VERSION}

# Codex
npm install -g ${AI_CODEX_PACKAGE}@${AI_CODEX_VERSION}

# Aider
pip install --user ${AI_AIDER_PACKAGE}

# Gemini CLI (optional — don't fail build if unavailable)
if [ "${AI_GEMINI_OPTIONAL}" = "true" ]; then
  npm install -g ${AI_GEMINI_PACKAGE} 2>/dev/null || echo "[05] Gemini CLI not available, skipping (optional)"
else
  npm install -g ${AI_GEMINI_PACKAGE}
fi

CODER_AI

echo "[05] AI tools installed."