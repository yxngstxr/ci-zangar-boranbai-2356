# ---- common setup for every k3s node (Amazon Linux 2023) ----
export HOME=/root
dnf -y install dnf-automatic jq
sed -i 's/^upgrade_type.*/upgrade_type = security/; s/^apply_updates.*/apply_updates = yes/' /etc/dnf/automatic.conf
systemctl enable --now dnf-automatic.timer
# Remote access only through SSM Session Manager: no SSH daemon.
systemctl disable --now sshd.service || true
systemctl mask sshd.service || true # nothing may start it again, not even after a reboot

IMDS_TOKEN=$(curl -sX PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
imds() { curl -s -H "X-aws-ec2-metadata-token: $IMDS_TOKEN" "http://169.254.169.254/latest/meta-data/$1"; }
AZ=$(imds placement/availability-zone)
NODE_IP=$(imds local-ipv4)

# The k3s join token comes from Secrets Manager via the instance profile: never in user data or git.
K3S_TOKEN=$(aws secretsmanager get-secret-value --region "$REGION" --secret-id "$K3S_SECRET_ID" --query SecretString --output text)
export K3S_TOKEN

# kubelet image credential provider: nodes pull from ECR with their instance role (no pull secret).
# k3s reads these default paths automatically.
mkdir -p /var/lib/rancher/credentialprovider/bin
curl -fsSL -o /var/lib/rancher/credentialprovider/bin/ecr-credential-provider \
  "https://storage.googleapis.com/k8s-artifacts-prod/binaries/cloud-provider-aws/v1.31.0/linux/amd64/ecr-credential-provider-linux-amd64"
chmod 0755 /var/lib/rancher/credentialprovider/bin/ecr-credential-provider
cat > /var/lib/rancher/credentialprovider/config.yaml <<'CFG'
apiVersion: kubelet.config.k8s.io/v1
kind: CredentialProviderConfig
providers:
  - name: ecr-credential-provider
    matchImages:
      - "*.dkr.ecr.*.amazonaws.com"
    defaultCacheDuration: "6h"
    apiVersion: credentialprovider.kubelet.k8s.io/v1
CFG
