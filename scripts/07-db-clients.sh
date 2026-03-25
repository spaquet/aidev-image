#!/usr/bin/env bash
set -euo pipefail

echo "[07] Installing database clients..."

# PostgreSQL client
apt-get install -y postgresql-client

# MySQL client
apt-get install -y mysql-client

# MongoDB shell (mongosh)
curl -fsSL https://www.mongodb.org/static/pgp/server-7.0.asc | \
  gpg --dearmor -o /usr/share/keyrings/mongodb-server-7.0.gpg
echo "deb [signed-by=/usr/share/keyrings/mongodb-server-7.0.gpg] https://repo.mongodb.org/apt/ubuntu noble/mongodb-org/7.0 multiverse" \
  > /etc/apt/sources.list.d/mongodb-org-7.0.list
apt-get update
apt-get install -y mongodb-mongosh

# Redis CLI
apt-get install -y redis-tools

# SQLite
apt-get install -y sqlite3

echo "[07] Database clients installed."