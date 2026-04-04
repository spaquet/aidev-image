#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# ── Full system update ──
apt-get update
apt-get upgrade -y
apt-get dist-upgrade -y

# ── Core system packages ──
apt-get install -y \
  build-essential \
  curl \
  wget \
  git \
  git-lfs \
  unzip \
  zip \
  tar \
  gzip \
  bzip2 \
  xz-utils \
  ca-certificates \
  gnupg \
  lsb-release \
  software-properties-common \
  apt-transport-https \
  locales \
  tzdata \
  openssh-server \
  sudo \
  tmux \
  zsh \
  htop \
  btop \
  tree \
  less \
  man-db \
  file \
  strace \
  iproute2 \
  dnsutils \
  net-tools \
  iputils-ping \
  libssl-dev \
  libffi-dev \
  libreadline-dev \
  libyaml-dev \
  libxml2-dev \
  python3-dev \
  libxslt1-dev \
  libncurses5-dev \
  libgdbm-dev \
  libgmp-dev \
  zlib1g-dev \
  python3-pip \
  pkg-config \
  autoconf \
  automake \
  libtool \
  bison \
  flex \
  re2c \
  cmake \
  libpq-dev \
  libmysqlclient-dev \
  libsqlite3-dev \
  libcurl4-openssl-dev \
  libjpeg-dev \
  libpng-dev \
  libfreetype6-dev \
  libonig-dev \
  libzip-dev

# ── Locale ──
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# ── Timezone ──
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
echo "UTC" > /etc/timezone

# ── Git LFS ──
git lfs install --system

# ── Install yq (YAML parser for scripts) ──
ARCH=$(uname -m)
case "$ARCH" in
  x86_64)  YQ_ARCH="amd64" ;;
  aarch64) YQ_ARCH="arm64" ;;
  *)       echo "ERROR: unsupported architecture: $ARCH"; exit 1 ;;
esac
curl -sL "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${YQ_ARCH}" -o /usr/local/bin/yq
chmod +x /usr/local/bin/yq

echo "[01] System base complete."