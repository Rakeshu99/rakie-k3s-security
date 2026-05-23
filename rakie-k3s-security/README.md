# 🔐 Rakie E-Commerce — Kubernetes Security Hardening

> **Enterprise Architecture Design CA2** · TU Dublin · May 2026  
> Platform: K3s v1.34.6 · Ubuntu 24 LTS · VirtualBox  
> Namespace: `rakie` · 5 Node.js microservices + PostgreSQL

---

## What This Project Demonstrates

A complete **security review, hardening, and observability implementation** of a production-style Kubernetes e-commerce platform — covering the full DevSecOps lifecycle from threat identification to remediation with live evidence.

| Skill Area | What Was Done |
|---|---|
| **Kubernetes Security** | NetworkPolicy default-deny, securityContext hardening, credential management |
| **Container Security** | Trivy image scanning (CVE triage), kubeaudit posture review (32→19 errors) |
| **Penetration Testing** | Live container exec tests — lateral movement proven before/after fix |
| **Observability** | Prometheus + Grafana stack, structured JSON logging, X-Request-Id tracing |
| **Incident Diagnosis** | 3-state failure scenario with root-cause identification under 60 seconds |
| **GitOps / IaC** | All security controls as version-controlled Kubernetes manifests |

---

## Architecture

### Before Hardening — Flat Trust Zone
```
Internet → Traefik (HTTP, NodePort 30080)
            └─ gateway:3000
                └─ checkout:3001
                    ├─ pricing:3002   ──────────────────┐
                    ├─ inventory:3003 ──────────────────┤  ALL pods can reach
                    └─ postgres:5432 ←──────────────────┘  postgres directly
                                                            NO NetworkPolicy
```

### After Hardening — Least-Privilege
```
Internet → Traefik (HTTP, NodePort 30080)
            └─ gateway:3000
                └─ checkout:3001
                    ├─ pricing:3002   ──── BLOCKED ──── postgres:5432
                    ├─ inventory:3003 ──── BLOCKED ────     ↑
                    └─────────────────── ALLOWED ──────────┘

NetworkPolicy: default-deny-all + 5 scoped allow rules
securityContext: allowPrivEsc:false, drop:ALL, readOnlyFS:true
Credentials: base64 data field, imperative creation (no plaintext)
JSON Logging: timestamp, level, service, requestId, durationMs on all services
```

Full architecture diagrams in [`docs/architecture/`](docs/architecture/).

---

## Security Findings & Remediation

| # | Finding | Severity | CVSS | Status |
|---|---|---|---|---|
| P1 | No NetworkPolicy — flat trust zone | Critical | 9.8 | ✅ FIXED |
| P2 | CVE-2026-31789 OpenSSL heap overflow | Critical | 9.8 | 📋 Recommended |
| P3 | CVE-2026-42033 axios prototype pollution | High | 8.1 | 📋 Recommended |
| P4 | allowPrivilegeEscalation:true on all pods | High | 7.8 | ✅ FIXED |
| P5 | readOnlyRootFilesystem:false | Medium | 5.5 | ✅ FIXED |
| P6 | Default SA token automounted | High | 7.5 | 📋 Recommended |
| P7 | Plaintext credentials in secret.yaml | High | 7.5 | ✅ FIXED |
| P8 | HTTP-only ingress, no TLS | Medium | 5.9 | 📋 Recommended |

---

## Repository Structure

```
rakie-k3s-security/
├── k8s/
│   ├── base/                    # Deployment manifests for all 5 services
│   ├── networkpolicy/           # Default-deny + 5 scoped allow rules
│   ├── securitycontext/         # Hardened securityContext patches
│   └── secrets/                 # Base64 secret.yaml (no plaintext)
├── services/
│   ├── gateway/                 # Node.js — structured JSON logging
│   ├── checkout/                # Node.js — sole DB writer, axios calls
│   ├── pricing/                 # Node.js — read-only pricing lookup
│   └── inventory/               # Node.js — read-only stock lookup
├── monitoring/
│   ├── prometheus/              # kube-prometheus-stack Helm values
│   └── grafana/                 # Dashboard JSON exports
├── security/
│   ├── trivy/                   # Scan results + remediation commands
│   ├── kubeaudit/               # Before/after audit reports
│   └── pentest/                 # Container penetration test scripts
├── .github/workflows/           # CI/CD — Trivy scan on every push
└── docs/
    ├── architecture/            # Diagram A + B descriptions
    ├── SECURITY_FINDINGS.md     # Full findings with CVSS
    ├── REMEDIATION_LOG.md       # What was fixed and when
    └── OBSERVABILITY.md         # Logging + monitoring setup guide
```

---

## Quick Start

### Prerequisites
- K3s v1.34.6+ on Ubuntu 24 LTS
- kubectl, helm 3.x
- Docker (for image builds)

### Deploy Base Platform
```bash
# Apply all base manifests
kubectl apply -f k8s/base/

# Verify all pods running
kubectl get pods -n rakie
```

### Apply Security Hardening
```bash
# 1. NetworkPolicy — apply first (breaks lateral movement immediately)
kubectl apply -f k8s/networkpolicy/

# 2. SecurityContext — patch all deployments
kubectl apply -f k8s/securitycontext/

# 3. Recreate secret with hardened credentials
kubectl delete secret postgres-secret -n rakie
kubectl apply -f k8s/secrets/secret.yaml

# 4. Verify — test lateral movement is blocked
kubectl exec -n rakie deploy/inventory -- nc -zv postgres-svc 5432
# Expected: nc: bad address (BLOCKED)

kubectl exec -n rakie deploy/checkout -- nc -zv postgres-svc 5432
# Expected: open (ALLOWED — checkout is sole DB writer)
```

### Deploy Monitoring Stack
```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
kubectl create namespace monitoring
helm install monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  -f monitoring/prometheus/values.yaml
```

---

## Security Controls Detail

### NetworkPolicy (`k8s/networkpolicy/`)
Six objects: `default-deny-all` + five scoped allow rules enforcing the single-writer pattern at the network layer. Pricing and inventory pods cannot reach postgres regardless of application-level vulnerabilities.

### SecurityContext (`k8s/securitycontext/`)
All four application deployments patched with:
- `allowPrivilegeEscalation: false` — prevents setuid escalation to root
- `capabilities: drop: [ALL]` — removes all Linux capabilities
- `readOnlyRootFilesystem: true` — prevents binary injection

### Credentials (`k8s/secrets/`)
Secret recreated using `kubectl create secret generic` — values stored as base64 in the `data:` field, never in `stringData:`. The `secret.yaml` in this repo shows the structure; actual values are environment-specific.

> ⚠️ **Note**: base64 is encoding, not encryption. Production fix: [Bitnami Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets)

---

## Observability

### Structured JSON Logging
Every service emits structured JSON to stdout on every request:
```json
{
  "timestamp": "2026-05-23T16:11:12.678Z",
  "level": "info",
  "service": "checkout",
  "message": "order confirmed",
  "requestId": "ca2-json-final",
  "orderId": 140,
  "sku": "SKU-001",
  "status": "confirmed",
  "durationMs": 213
}
```

### Failure Diagnosis Workflow
With structured JSON + X-Request-Id correlation, root cause identification takes under 60 seconds:

```
1. kubectl logs -n rakie deploy/gateway   → 503 on requestId X
2. kubectl logs -n rakie deploy/checkout  → ECONNREFUSED inventory-svc:3003 on requestId X
3. kubectl get pods -n rakie              → inventory: 0/0 Running
   Root cause: inventory pod down. Fix: kubectl scale deploy/inventory --replicas=1
```

Full scenario documented in [`docs/OBSERVABILITY.md`](docs/OBSERVABILITY.md).

---

## CI/CD Security Pipeline

Every push triggers Trivy scanning via GitHub Actions (`.github/workflows/trivy-scan.yml`):
- Scans all 4 application images
- Fails on CRITICAL CVEs (configurable threshold)
- Results uploaded to GitHub Security tab

---

## CVE Remediation Commands

```bash
# Fix CVE-2026-31789 (OpenSSL CRITICAL, CVSS 9.8) — add to all Dockerfiles
RUN apk upgrade --no-cache libcrypto3 libssl3

# Fix CVE-2026-42033 (axios HIGH, CVSS 8.1) — checkout + gateway
npm install axios@1.15.2

# Rebuild and redeploy
docker build -t rakie-checkout:hardened ./services/checkout
kubectl set image deployment/checkout checkout=rakie-checkout:hardened -n rakie
```

---

## Tools Used

| Tool | Version | Purpose |
|---|---|---|
| [Trivy](https://trivy.dev) | v0.70.0 | Container image vulnerability scanning |
| [kubeaudit](https://github.com/Shopify/kubeaudit) | v0.22.2 | Kubernetes cluster posture review |
| [kube-prometheus-stack](https://github.com/prometheus-community/helm-charts) | Helm | Prometheus + Grafana + AlertManager |
| K3s | v1.34.6 | Lightweight Kubernetes distribution |

---

## Key Metrics

- **40% reduction** in kubeaudit errors (32 → 19)
- **4 security controls** applied with live before/after evidence
- **2 critical CVEs** identified with exact fix commands
- **<60 seconds** to root-cause diagnosis using structured logging
- **0 open paths** from pricing/inventory to postgres after NetworkPolicy

---

## Author

**Rakesh Uday Kumar** · [GitHub @Rakeshu99](https://github.com/Rakeshu99)  
MSc · TU Dublin · Cloud & DevOps  
_Open to DevOps, DevSecOps, and Platform Engineering roles_
