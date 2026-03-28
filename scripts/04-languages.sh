#!/usr/bin/env bash
set -euo pipefail

echo "[04] Installing language runtimes via mise..."

# ── Read versions from manifest ──
source /build/scripts/parse-manifest.sh

# ── Install mise system-wide ──
curl https://mise.run | sh
mv ~/.local/bin/mise /usr/local/bin/mise
chmod 755 /usr/local/bin/mise

# ── Install runtimes as coder user ──
su - coder -s /bin/bash << CODER_LANGS
set -euo pipefail
export PATH="\$HOME/.local/share/mise/shims:\$HOME/.local/bin:\$PATH"
hash -r
eval "\$(mise activate bash)"
hash -r

# Go
/usr/local/bin/mise use --global go@${LANG_GO_VERSION}
go version

# Node.js
mise use --global node@${LANG_NODE_VERSION}
node --version
npm install -g yarn pnpm

# Ruby (multiple versions from manifest)
for v in ${LANG_RUBY_VERSIONS}; do
  mise install ruby@\$v
done
mise use --global ruby@${LANG_RUBY_DEFAULT}
ruby --version
gem install rails -v "${LANG_RAILS_VERSION}" --no-document
gem install bundler --no-document

# Python (multiple versions from manifest)
for v in ${LANG_PYTHON_VERSIONS}; do
  mise install python@\$v
done
mise use --global python@${LANG_PYTHON_DEFAULT}
python3 --version
curl -LsSf https://astral.sh/uv/install.sh | sh
uv self update

# PHP (optional - may fail on some systems)
if MISE_VERBOSE=1 /usr/local/bin/mise use --global php@${LANG_PHP_VERSION} 2>&1; then
  php --version
  curl -sS https://getcomposer.org/installer | php
  mv composer.phar ~/.local/bin/composer
  chmod +x ~/.local/bin/composer
  echo "✓ PHP installed"
else
  echo "⚠ PHP installation skipped (optional)"
fi

# Bun (JavaScript runtime)
if curl -fsSL https://bun.sh/install | bash 2>&1; then
  echo "✓ Bun installed"
else
  echo "⚠ Bun installation skipped"
fi

# Deno (TypeScript/JavaScript runtime)
if curl -fsSL https://deno.land/x/install/install.sh | sh 2>&1; then
  echo "✓ Deno installed"
else
  echo "⚠ Deno installation skipped"
fi

CODER_LANGS

echo "[04] Language runtimes installed."