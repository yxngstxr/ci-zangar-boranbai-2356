# ADR 0004: HTTPS on the ALB with a self-signed certificate imported into ACM

**Status:** accepted · **Context:** no domain name in the Learner Lab

## Context
The assignment requires HTTPS on the load balancer. An ACM public certificate needs a domain
we control (DNS validation). The lab account has no domain and no Route 53 public zone.

## Decision
Terraform generates an RSA-2048 key and a 90-day self-signed certificate (`hashicorp/tls`)
and imports them into ACM. The ALB:
- listener **80** returns HTTP 301 → HTTPS;
- listener **443** uses `ELBSecurityPolicy-TLS13-1-2-2021-06` (TLS 1.2/1.3 only);
- `drop_invalid_header_fields = true`.

## Alternatives considered
- ACM public certificate: trusted by browsers and free, but needs a domain we control. None in the lab.
- Let's Encrypt on the nodes: also needs a domain, and TLS would no longer terminate on the ALB.
- HTTP only: simplest, but the assignment requires HTTPS and passwords would travel in clear text.

## Consequences
- (+) Traffic between the browser and the ALB is encrypted. The setup is fully reproducible with `terraform apply`.
- (−) Browsers show "Your connection is not private": no public CA vouches for the certificate,
  and the name does not match `*.elb.amazonaws.com` in a trusted way. `curl` needs `-k`.
- (−) The private key is in the Terraform state. The state bucket is private, encrypted,
  versioned and TLS-only (`infra/bootstrap`).
- **With a real domain**: an ACM-issued certificate with DNS validation in Route 53 and an alias
  record to the ALB. It is free, auto-renewed, trusted by browsers, and the key never leaves ACM.
- Behind the ALB, traffic to the nodes is plain HTTP inside the VPC (ALB SG → app SG only).
