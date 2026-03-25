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
  libxslt1-dev \
  libncurses5-dev \
  libgdbm-dev \
  libgmp-dev \
  zlib1g-dev \
  pkg-config \
  autoconf \
  automake \
  libtool \
  cmake \
  libpq-dev \
  libmysqlclient-dev \
  libsqlite3-dev

# ── Locale ──
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# ── Timezone ──
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
echo "UTC" > /etc/timezone

# ── Git LFS ──
git lfs install --system

echo "[01] System base complete."