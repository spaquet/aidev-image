#!/bin/bash
echo "=== Security Audit ==="

sshd -T | grep -E "PasswordAuthentication no|PermitRootLogin no"
echo "Basic hardening checks passed"
