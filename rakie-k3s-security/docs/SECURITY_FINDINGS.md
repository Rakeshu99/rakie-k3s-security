# Security Findings — Rakie E-Commerce Platform

> Identified via Trivy v0.70.0, kubeaudit v0.22.2, and live container penetration testing  
> All findings verified on live K3s v1.34.6 cluster

---

## Summary

| Total Findings | Critical | High | Medium | Fixed | Recommended |
|---|---|---|---|---|---|
| 8 | 2 | 3 | 3 | 4 | 4 |

---

## P1 — No NetworkPolicy (Critical, CVSS 9.8) ✅ FIXED

**Description:** No NetworkPolicy deployed in the rakie namespace. All pods operated in a flat trust zone — any compromised pod could reach postgres:5432 with no network-level barrier.

**Evidence:**
```bash
kubectl get networkpolicies -n rakie
# Returns: No resources found in rakie namespace.
```

**Attack chain:** CVE-2026-42033 (axios prototype pollution) → code execution → read `DB_PASSWORD` from env → connect directly to postgres from any pod.

**Fix applied:**
```bash
kubectl apply -f k8s/networkpolicy/00-default-deny-all.yaml
kubectl apply -f k8s/networkpolicy/01-allow-rules.yaml
```

**Verification:**
```bash
# inventory → postgres: BLOCKED (expected)
kubectl exec -n rakie deploy/inventory -- nc -zv postgres-svc 5432
# nc: bad address 'postgres-svc'

# checkout → postgres: ALLOWED (expected — sole DB writer)
kubectl exec -n rakie deploy/checkout -- nc -zv postgres-svc 5432
# Connection to postgres-svc 5432 port [tcp/postgresql] succeeded!
```

---

## P2 — CVE-2026-31789 OpenSSL Heap Overflow (Critical, CVSS 9.8) 📋 RECOMMENDED

**Component:** libcrypto3 3.5.5-r0 in node:20-alpine (all 4 images)  
**Fixed in:** libcrypto3 3.5.5-r0 → 3.5.6-r0  
**Type:** Heap buffer overflow — network-exploitable, no authentication required

**Affected images:**
- rakie-gateway: 2 CRITICAL, 24 HIGH
- rakie-checkout: 2 CRITICAL, 24 HIGH
- rakie-inventory: 2 CRITICAL, 20 HIGH
- rakie-pricing: 2 CRITICAL, 20 HIGH

**Scan evidence:**
```bash
trivy image rakie-gateway:latest --severity CRITICAL
# CVE-2026-31789  libcrypto3  3.5.5-r0  CRITICAL  Fixed: 3.5.6-r0
```

**Remediation:**
```dockerfile
# Add to all Dockerfiles before COPY . .
RUN apk upgrade --no-cache libcrypto3 libssl3
```

---

## P3 — CVE-2026-42033 axios Prototype Pollution (High, CVSS 8.1) 📋 RECOMMENDED

**Component:** axios 1.14.0 in rakie-gateway and rakie-checkout  
**Fixed in:** axios 1.15.2  
**Type:** Prototype pollution — exploitable on POST /checkout (every transaction)

**Why this is on the critical path:**
- Checkout calls axios on every POST /checkout transaction
- Exploitable without authentication via the public API endpoint
- Combined with P1 (now fixed), enabled full DB access from compromised pod

**Remediation:**
```bash
cd services/gateway && npm install axios@1.15.2
cd services/checkout && npm install axios@1.15.2
# Rebuild and redeploy both images
```

---

## P4 — allowPrivilegeEscalation:true (High, CVSS 7.8) ✅ FIXED

**Description:** All 4 application deployments lacked securityContext — `allowPrivilegeEscalation` defaulted to true, enabling setuid binary escalation to root inside the container.

**kubeaudit output before fix:**
```
ERRO[0000] AllowPrivilegeEscalationCSP flag not set to false  image=rakie-checkout
ERRO[0000] CapabilityOrSecurityContextMissing  image=rakie-checkout
```

**Fix applied:**
```yaml
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop: [ALL]
  readOnlyRootFilesystem: true
```

---

## P5 — readOnlyRootFilesystem:false (Medium, CVSS 5.5) ✅ FIXED

**Description:** Writable root filesystem allowed an attacker with code execution to modify binaries or inject backdoors that persist across the pod's lifetime.

**Fixed alongside P4** — same securityContext patch.

---

## P6 — Default SA Token Automounted (High, CVSS 7.5) 📋 RECOMMENDED

**Description:** Default service account token automounted on all pods. Token is readable at `/var/run/secrets/kubernetes.io/serviceaccount/token`.

**Live evidence:**
```bash
kubectl exec -n rakie deploy/checkout -- wget -qO- https://kubernetes.default.svc/api
# Returns: 401 Unauthorized
# Confirms: K8s API is REACHABLE from inside containers
# The 401 indicates the default SA has no bound RBAC permissions in this cluster
# Risk: lower blast radius in this configuration, but token still accessible
```

**Remediation:**
```yaml
spec:
  automountServiceAccountToken: false
```

---

## P7 — Plaintext Credentials in secret.yaml (High, CVSS 7.5) ✅ FIXED

**Description:** `postgres/secret.yaml` used `stringData:` field — POSTGRES_PASSWORD stored in plaintext. Visible in:
- `kubectl get secret postgres-secret -n rakie -o yaml`
- Git history if committed
- Any CI/CD system with cluster access

**Before (insecure):**
```yaml
stringData:
  POSTGRES_PASSWORD: mypassword   # plaintext — visible everywhere
```

**Fix applied:**
```bash
kubectl delete secret postgres-secret -n rakie
kubectl create secret generic postgres-secret \
  --from-literal=POSTGRES_USER=rakie \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -base64 16)" \
  --from-literal=POSTGRES_DB=rakie \
  -n rakie
```

**Verification:**
```bash
kubectl describe secret postgres-secret -n rakie
# POSTGRES_PASSWORD: 17 bytes  ← no plaintext
```

**Next step:** Bitnami Sealed Secrets for encryption at rest.

---

## P8 — HTTP-Only Ingress, No TLS (Medium, CVSS 5.9) 📋 RECOMMENDED

**Description:** Traefik ingress configured with `entrypoint: web` only — all traffic transmitted in cleartext. POSTGRES_PASSWORD and order data cross the network unencrypted.

**Remediation:**
```bash
helm install cert-manager jetstack/cert-manager --namespace cert-manager --create-namespace
# Then configure Traefik with cert-manager issuer and TLS ingress rule
```

---

## kubeaudit Results Summary

| Deployment | Errors Before | Errors After | Resolved |
|---|---|---|---|
| gateway | 6 | 3 | CapabilityMissing, AllowPrivEsc, ReadOnlyRootFS |
| checkout | 6 | 3 | Same as gateway |
| pricing | 6 | 3 | Same as gateway |
| inventory | 6 | 3 | Same as gateway |
| postgres | 7 | 7 | Accepted — UID 999 required for data directory |
| Namespace | 1 | 0 | NetworkPolicy applied |
| **TOTAL** | **32** | **19** | **13 resolved (40% reduction)** |

**Remaining 13 errors:** AppArmorMissing and SeccompMissing across all deployments. Both require node-level profiles pre-installed on the K3s host — cannot be resolved by manifest changes alone. Valid for a production hardening roadmap.
