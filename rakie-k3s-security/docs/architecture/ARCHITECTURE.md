# Architecture Documentation

## Diagram A — Current State (Before Security Fixes)

### Description
The system before any security hardening. Single trust boundary: the cluster node itself.

**Entry point:** Traefik on NodePort 30080 (HTTP only — no TLS)

**Internal services (flat trust zone):**
- gateway:3000 — entry, routes to checkout
- checkout:3001 — sole DB writer, calls pricing and inventory
- pricing:3002 — read-only pricing lookup
- inventory:3003 — read-only stock lookup
- postgres:5432 — database

**Security weaknesses visible:**
- No NetworkPolicy — all pods can reach postgres:5432
- No securityContext — allowPrivilegeEscalation defaults to true
- Credentials in plaintext stringData in secret.yaml
- HTTP only — no TLS on ingress
- Default SA token automounted on all pods

```
┌─────────────────────────────────────────────────────────┐
│  Kubernetes Node (single trust boundary)                │
│                                                         │
│  [Internet] → [Traefik HTTP :30080]                     │
│                    ↓                                    │
│               [gateway:3000]                            │
│                    ↓                                    │
│               [checkout:3001]                           │
│              ↙          ↘          ↘                    │
│    [pricing:3002]  [inventory:3003]  [postgres:5432]    │
│         │                │               ↑             │
│         └────────────────┴───────────────┘             │
│              ALL pods can reach postgres                │
│                 (no NetworkPolicy)                      │
└─────────────────────────────────────────────────────────┘
```

---

## Diagram B — Improved State (After Security Fixes)

### Security improvements across 4 dimensions:

**1. Network trust (NetworkPolicy)**
- default-deny-all applied to rakie namespace
- 5 scoped allow rules: external→traefik→gateway→checkout→{pricing,inventory,postgres}
- pricing → postgres: BLOCKED
- inventory → postgres: BLOCKED
- Any pod → Kubernetes API: BLOCKED

**2. Workload security (securityContext)**
- allowPrivilegeEscalation: false on all 4 app deployments
- capabilities.drop: [ALL]
- readOnlyRootFilesystem: true
- runAsNonRoot: true (UID 1000)

**3. Credential security**
- secret.yaml: data: field with base64 values (no plaintext)
- Created imperatively (kubectl create secret generic)
- Next: Bitnami Sealed Secrets for encryption at rest

**4. Observability**
- Structured JSON logging on all 4 services
- X-Request-Id correlation across service boundaries
- Prometheus + Grafana in isolated monitoring namespace
- 13 ServiceMonitors, 35 PrometheusRules

```
┌──────────────────────────────────────────────────────────────┐
│  Kubernetes Namespace: rakie                                 │
│  NetworkPolicy: default-deny-all applied ✓                   │
│                                                              │
│  [Internet] → [Traefik HTTP :30080]                          │
│                     ALLOWED ↓                                │
│               [gateway:3000] ✓ securityContext hardened      │
│                     ALLOWED ↓                                │
│               [checkout:3001] ✓ securityContext hardened     │
│         ALLOWED ↙   ALLOWED ↙   ALLOWED ↓                   │
│  [pricing:3002] [inventory:3003] [postgres:5432]             │
│       ✓ hardened    ✓ hardened   ✓ base64 credentials        │
│                                                              │
│  pricing → postgres:   ✗ BLOCKED (NetworkPolicy: DENIED)     │
│  inventory → postgres: ✗ BLOCKED (NetworkPolicy: DENIED)     │
│  Any pod → K8s API:    ✗ BLOCKED (NetworkPolicy: DENIED)     │
└──────────────────────────────────────────────────────────────┘

┌──────────────────────────────────────────────────────────────┐
│  Kubernetes Namespace: monitoring (isolated)                 │
│  [Prometheus] ──scrapes──→ [Grafana :32000]                  │
│  13 ServiceMonitors, 35 PrometheusRules                      │
└──────────────────────────────────────────────────────────────┘
```

**Recommended next steps (not yet applied):**
- Rebuild images: `apk upgrade libcrypto3 libssl3` (fixes CVE-2026-31789)
- Upgrade axios to 1.15.2 (fixes CVE-2026-42033)
- automountServiceAccountToken: false on all deployments
- Bitnami Sealed Secrets
- cert-manager + TLS on Traefik ingress
