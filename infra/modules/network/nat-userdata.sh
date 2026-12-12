#!/bin/bash
# NAT instance bootstrap (Amazon Linux 2023). No secrets here.
set -euo pipefail

# t3.nano has 512 MB RAM: dnf gets OOM-killed while loading repo metadata without swap.
# The AMI also enables zram swap, which lives in that same RAM and by default is preferred
# over disk swap: give the swap file the higher priority (kept after a reboot).
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=1024
  chmod 600 /swapfile
  mkswap /swapfile
  echo "/swapfile none swap defaults,pri=200 0 0" >> /etc/fstab
fi
swapon -a

dnf -y install iptables-services dnf-automatic
# Automatic security updates.
sed -i 's/^upgrade_type.*/upgrade_type = security/; s/^apply_updates.*/apply_updates = yes/' /etc/dnf/automatic.conf
systemctl enable --now dnf-automatic.timer

# Forward and masquerade traffic from the private subnets.
echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/90-nat.conf
sysctl -p /etc/sysctl.d/90-nat.conf
IFACE=$(ip route show default | awk '{print $5; exit}')
iptables -t nat -F POSTROUTING
iptables -t nat -A POSTROUTING -o "$IFACE" -j MASQUERADE
iptables -F FORWARD
iptables -A FORWARD -j ACCEPT
service iptables save
systemctl enable --now iptables

# Remote access only through SSM Session Manager: no SSH daemon.
systemctl disable --now sshd.service || true
systemctl mask sshd.service || true # nothing may start it again, not even after a reboot
