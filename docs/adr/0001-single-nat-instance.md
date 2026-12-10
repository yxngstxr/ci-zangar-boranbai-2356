# ADR 0001: One NAT instance instead of NAT Gateways

**Status:** accepted · **Variant:** monthly budget 15 USD

## Context
The app and db subnets in both AZs need outbound internet access (packages, ECR,
Secrets Manager, SSM). The AWS-native answer is one NAT Gateway per AZ.
A NAT Gateway costs about $0.045/h, roughly $33/month each, plus $0.045/GB. Two of them
would cost more than four times the whole monthly budget of $15.

## Decision
One **NAT instance** (`t3.nano`, Amazon Linux 2023, iptables MASQUERADE,
`source_dest_check = false`) in `public-a`, shared by both AZs. Both private route
tables send `0.0.0.0/0` to its ENI. An **S3 gateway endpoint** (free) takes S3 traffic
(backups, attachments) off the NAT.

## Alternatives considered
| Option | Cost/month | Availability |
|---|---|---|
| 2 NAT Gateways (one per AZ) | ~$66 + data | highest, AZ-independent |
| 1 NAT Gateway | ~$33 + data | managed, but single-AZ |
| **1 NAT instance t3.nano** | **~$3.8** | single instance, self-managed |
| No NAT (public IPs on all nodes) | IPv4 $3.6 per node | breaks the 3-tier isolation |

## Consequences
- (+) Fits the budget. Private tiers have no public IPs and are not reachable from the internet.
- (−) It is a single point of failure for **egress only**. If `us-east-1a` fails, nodes in
  `us-east-1b` keep serving traffic through the ALB (inbound does not use the NAT), but they
  cannot pull new images or install packages until the NAT is recreated
  (`terraform apply`, ~2 min).
- (−) We patch it ourselves (`dnf-automatic`, security updates only).
- In production we would use one NAT Gateway per AZ.
