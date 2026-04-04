#!/usr/bin/env bash
set -euo pipefail

echo "[02b] Configuring SSH login banner (MOTD)..."

# ═══════════════════════════════════════════════════════
# PAM MOTD SETUP
# Displays a branded message on SSH login
# ═══════════════════════════════════════════════════════

# Remove Ubuntu's default MOTD scripts
rm -f /etc/update-motd.d/*

# Create the update-motd.d directory
mkdir -p /etc/update-motd.d

# Copy the MOTD content file for reference
cp /build/config/motd.txt /etc/update-motd.d/00-banner-content.txt

# Create the main motd script that displays the banner (only our custom banner)
cat > /etc/update-motd.d/10-banner << 'MOTD_SCRIPT'
#!/bin/bash
cat /etc/update-motd.d/00-banner-content.txt
MOTD_SCRIPT

chmod 755 /etc/update-motd.d/10-banner

# Enable MOTD display in SSH (update the sshd_config we created earlier)
sed -i 's/PrintMotd no/PrintMotd yes/' /etc/ssh/sshd_config.d/99-aidev-hardened.conf

# Disable dynamic MOTD generation (removes Ubuntu's system messages)
chmod -x /etc/update-motd.d/* 2>/dev/null || true
chmod +x /etc/update-motd.d/10-banner

# Ensure pam_motd is configured for the SSH session
# The pam_motd module is usually included by default in Ubuntu
if ! grep -q "pam_motd" /etc/pam.d/sshd; then
  echo "session optional pam_motd.so motd=/run/motd.dynamic" >> /etc/pam.d/sshd
fi

echo "[02b] MOTD configuration complete."
