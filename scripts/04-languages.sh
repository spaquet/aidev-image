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
su - coder << CODER_LANGS
set -euo pipefail
eval "\$(mise activate bash)"

# Go
mise use --global go@${LANG_GO_VERSION}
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

# PHP
mise use --global php@${LANG_PHP_VERSION}
php --version
curl -sS https://getcomposer.org/installer | php
mv composer.phar ~/.local/bin/composer
chmod +x ~/.local/bin/composer

CODER_LANGS

echo "[04] Language runtimes installed."