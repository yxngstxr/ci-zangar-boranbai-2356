# ---- common hardening for every DB-tier VM (Amazon Linux 2023) ----
# Swap: package installs on small instances get OOM-killed without it.
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=1024
  chmod 600 /swapfile
  mkswap /swapfile
  echo "/swapfile none swap defaults 0 0" >> /etc/fstab
fi
swapon -a || true

dnf -y install dnf-automatic jq xfsprogs
# Automatic security updates only.
sed -i 's/^upgrade_type.*/upgrade_type = security/; s/^apply_updates.*/apply_updates = yes/' /etc/dnf/automatic.conf
systemctl enable --now dnf-automatic.timer
# Remote access only through SSM Session Manager: no SSH daemon at all.
systemctl disable --now sshd.service || true
systemctl mask sshd.service || true # nothing may start it again, not even after a reboot
