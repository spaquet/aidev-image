#!/usr/bin/env bash
set -euo pipefail

echo "[02] Starting security hardening..."

# ═══════════════════════════════════════════════════════
# KERNEL HARDENING (sysctl)
# CIS Benchmark 3.x — Network Parameters
# ═══════════════════════════════════════════════════════

cat > /etc/sysctl.d/99-aidev-hardening.conf << 'SYSCTL'
# ── Network security ──
# Disable IP forwarding (CIS 3.1.1)
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0

# Disable source routing (CIS 3.2.1)
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0

# Disable ICMP redirects (CIS 3.2.2)
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# Disable secure ICMP redirects (CIS 3.2.3)
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0

# Log martian packets (CIS 3.2.4)
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# Ignore broadcast ICMP (CIS 3.2.5)
net.ipv4.icmp_echo_ignore_broadcasts = 1

# Ignore bogus ICMP errors (CIS 3.2.6)
net.ipv4.icmp_ignore_bogus_error_responses = 1

# Enable reverse path filtering (CIS 3.2.7)
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1

# Enable TCP SYN cookies (CIS 3.2.8)
net.ipv4.tcp_syncookies = 1

# Disable IPv6 router advertisements (CIS 3.2.9)
net.ipv6.conf.all.accept_ra = 0
net.ipv6.conf.default.accept_ra = 0

# ── Kernel security ──
# Restrict dmesg (CIS 1.5.2)
kernel.dmesg_restrict = 1

# Restrict kernel pointers (CIS 1.5.3)
kernel.kptr_restrict = 2

# Enable ASLR (CIS 1.5.4)
kernel.randomize_va_space = 2

# Restrict ptrace (prevent process snooping)
kernel.yama.ptrace_scope = 2

# Restrict unprivileged user namespaces (prevents container escapes)
kernel.unprivileged_userns_clone = 0

# Restrict BPF (CIS 1.5.1)
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2

# Restrict loading kernel modules (after boot)
kernel.modules_disabled = 1

# ── Memory protection ──
# Restrict core dumps (CIS 1.5.5)
fs.suid_dumpable = 0

# Protect symlinks and hardlinks (CIS 1.1.10)
fs.protected_symlinks = 1
fs.protected_hardlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2
SYSCTL

sysctl --system

# ═══════════════════════════════════════════════════════
# SSH HARDENING
# CIS Benchmark 5.2 — SSH Server Configuration
# ═══════════════════════════════════════════════════════

cat > /etc/ssh/sshd_config.d/99-aidev-hardened.conf << 'SSHD'
# ── Authentication ──
PermitRootLogin no
PasswordAuthentication no
PermitEmptyPasswords no
ChallengeResponseAuthentication no
KbdInteractiveAuthentication no
UsePAM yes

# ── Key exchange and ciphers (modern only) ──
KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
HostKeyAlgorithms ssh-ed25519,rsa-sha2-512,rsa-sha2-256

# ── Session security ──
MaxAuthTries 3
MaxSessions 10
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2

# ── Access control ──
AllowUsers coder
DenyUsers root
AllowAgentForwarding yes
AllowTcpForwarding yes
X11Forwarding no
PermitTunnel no
GatewayPorts no
PermitUserEnvironment no

# ── Logging ──
LogLevel VERBOSE
SyslogFacility AUTH

# ── Misc ──
Banner /etc/ssh/banner
PrintMotd no
PrintLastLog yes
TCPKeepAlive yes
Compression no
StrictModes yes
SSHD

# Create SSH privilege separation directory
mkdir -p /run/sshd
chmod 755 /run/sshd

# SSH login banner (security warning)
cat > /etc/ssh/banner << 'BANNER'
╔══════════════════════════════════════════════════════╗
║  AI Dev Sandbox — Managed Development Environment    ║
║  Unauthorized access is prohibited and logged.       ║
╚══════════════════════════════════════════════════════╝
BANNER

# ═══════════════════════════════════════════════════════
# FIREWALL (nftables)
# CIS Benchmark 3.4 — Firewall Configuration
# ═══════════════════════════════════════════════════════

apt-get install -y nftables
systemctl enable nftables

cat > /etc/nftables.conf << 'NFT'
#!/usr/sbin/nft -f
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority 0; policy drop;

        # Allow established/related connections
        ct state established,related accept

        # Allow loopback
        iifname "lo" accept

        # Drop invalid
        ct state invalid drop

        # Allow SSH (rate limited: 10 new connections per minute)
        tcp dport 22 ct state new limit rate 10/minute burst 20 packets accept
        tcp dport 22 ct state new drop

        # Allow ICMP (ping) with rate limiting
        ip protocol icmp limit rate 5/second burst 10 packets accept
        ip6 nexthdr icmpv6 limit rate 5/second burst 10 packets accept

        # Log and drop everything else
        limit rate 5/minute log prefix "[nftables-drop] " drop
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy accept;
        # Allow all outbound (for git, APIs, package managers, DB connections)
    }
}
NFT

# ═══════════════════════════════════════════════════════
# FILESYSTEM HARDENING
# CIS Benchmark 1.1 — Filesystem Configuration
# ═══════════════════════════════════════════════════════

# Restrict /tmp (noexec, nosuid, nodev)
cat >> /etc/fstab << 'FSTAB'
tmpfs /tmp tmpfs defaults,noexec,nosuid,nodev,size=2G 0 0
tmpfs /dev/shm tmpfs defaults,noexec,nosuid,nodev 0 0
FSTAB

# Disable unused filesystems (CIS 1.1.1)
mkdir -p /etc/modprobe.d
cat > /etc/modprobe.d/aidev-filesystems.conf << 'MODPROBE'
install cramfs /bin/true
install freevxfs /bin/true
install hfs /bin/true
install hfsplus /bin/true
install jffs2 /bin/true
install udf /bin/true
install usb-storage /bin/true
MODPROBE

# Disable unused network protocols
cat > /etc/modprobe.d/aidev-protocols.conf << 'MODPROBE'
install dccp /bin/true
install sctp /bin/true
install rds /bin/true
install tipc /bin/true
MODPROBE

# ═══════════════════════════════════════════════════════
# AUDIT FRAMEWORK
# CIS Benchmark 4.1 — Configure System Accounting
# ═══════════════════════════════════════════════════════

apt-get install -y auditd audispd-plugins

cat > /etc/audit/rules.d/aidev.rules << 'AUDIT'
# Delete all existing rules
-D

# Set buffer size
-b 8192

# Failure mode: 1 = printk, 2 = panic
-f 1

# Monitor time changes (CIS 4.1.3)
-a always,exit -F arch=b64 -S adjtimex -S settimeofday -k time-change
-a always,exit -F arch=b64 -S clock_settime -k time-change
-w /etc/localtime -p wa -k time-change

# Monitor user/group changes (CIS 4.1.4)
-w /etc/group -p wa -k identity
-w /etc/passwd -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/security/opasswd -p wa -k identity

# Monitor network config changes (CIS 4.1.5)
-a always,exit -F arch=b64 -S sethostname -S setdomainname -k system-locale
-w /etc/issue -p wa -k system-locale
-w /etc/issue.net -p wa -k system-locale
-w /etc/hosts -p wa -k system-locale

# Monitor login events (CIS 4.1.6)
-w /var/log/faillog -p wa -k logins
-w /var/log/lastlog -p wa -k logins
-w /var/log/tallylog -p wa -k logins

# Monitor session initiation (CIS 4.1.7)
-w /var/run/utmp -p wa -k session
-w /var/log/wtmp -p wa -k logins
-w /var/log/btmp -p wa -k logins

# Monitor sudo usage (CIS 4.1.8)
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers

# Monitor SSH config changes
-w /etc/ssh/sshd_config -p wa -k sshd
-w /etc/ssh/sshd_config.d/ -p wa -k sshd

# Monitor kernel module loading
-w /sbin/insmod -p x -k modules
-w /sbin/rmmod -p x -k modules
-w /sbin/modprobe -p x -k modules

# Make audit config immutable (requires reboot to change)
-e 2
AUDIT

systemctl enable auditd

# ═══════════════════════════════════════════════════════
# ADDITIONAL HARDENING
# ═══════════════════════════════════════════════════════

# Disable unnecessary services
systemctl disable --now avahi-daemon.service 2>/dev/null || true
systemctl disable --now cups.service 2>/dev/null || true
systemctl disable --now rpcbind.service 2>/dev/null || true
systemctl disable --now snapd.service 2>/dev/null || true
systemctl disable --now ModemManager.service 2>/dev/null || true

# Remove unnecessary packages
apt-get purge -y telnet rsh-client rsh-redone-client 2>/dev/null || true

# Set restrictive umask (CIS 5.4.4)
echo "umask 027" >> /etc/profile.d/aidev-umask.sh

# Restrict cron to root (CIS 5.1.8)
touch /etc/cron.allow
chmod 600 /etc/cron.allow
echo "root" > /etc/cron.allow
touch /etc/at.allow
chmod 600 /etc/at.allow
echo "root" > /etc/at.allow

# Set permissions on critical files (CIS 6.1.x)
chmod 644 /etc/passwd
chmod 640 /etc/shadow
chmod 644 /etc/group
chmod 640 /etc/gshadow
chown root:root /etc/passwd /etc/shadow /etc/group /etc/gshadow

# Password policy (even though we don't use passwords for SSH)
apt-get install -y libpam-pwquality
cat > /etc/security/pwquality.conf << 'PWQUALITY'
minlen = 14
dcredit = -1
ucredit = -1
ocredit = -1
lcredit = -1
PWQUALITY

# Restrict su to root only
echo "auth required pam_wheel.so use_uid" >> /etc/pam.d/su

# Core dumps disabled for coder user
cat > /etc/security/limits.d/aidev-coder.conf << 'LIMITS'
coder hard core 0
coder soft core 0
coder hard nproc 4096
coder soft nproc 2048
coder hard nofile 65536
coder soft nofile 32768
LIMITS

# Automatic security updates (unattended-upgrades)
apt-get install -y unattended-upgrades
cat > /etc/apt/apt.conf.d/20auto-upgrades << 'AUTOUPGRADE'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
AUTOUPGRADE

# AppArmor (CIS 1.6.1)
apt-get install -y apparmor apparmor-utils
systemctl enable apparmor

# fail2ban for SSH brute force protection
apt-get install -y fail2ban
cat > /etc/fail2ban/jail.local << 'FAIL2BAN'
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5
backend = systemd

[sshd]
enabled = true
port = ssh
filter = sshd
maxretry = 3
FAIL2BAN
systemctl enable fail2ban

echo "[02] Security hardening complete."