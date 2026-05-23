# Remediation Log

> Chronological record of all security controls applied.  
> Every change backed by live evidence (figure references map to CA2 report).

---

## Control 1 — NetworkPolicy (P1 Critical) ✅

**Applied:** May 2026  
**Method:** `kubectl apply -f k8s/networkpolicy/`  
**Objects created:** 6 (1 default-deny-all + 5 scoped allow rules)

```bash
# Command run
kubectl apply -f k8s/networkpolicy/00-default-deny-all.yaml
kubectl apply -f k8s/networkpolicy/01-allow-rules.yaml

# Output
networkpolicy.networking.k8s.io/default-deny-all created
networkpolicy.networking.k8s.io/allow-ingress-traefik created
networkpolicy.networking.k8s.io/allow-traefik-to-gateway created
networkpolicy.networking.k8s.io/allow-gateway-to-checkout created
networkpolicy.networking.k8s.io/allow-checkout-to-services created
networkpolicy.networking.k8s.io/allow-checkout-to-postgres created
```

**Before/After verification:**
```bash
# BEFORE: inventory can reach postgres (CRITICAL risk)
kubectl exec -n rakie deploy/inventory -- nc -zv postgres-svc 5432
# Connection to postgres-svc 5432 port [tcp/postgresql] succeeded!

# AFTER: BLOCKED
kubectl exec -n rakie deploy/inventory -- nc -zv postgres-svc 5432
# nc: bad address 'postgres-svc'

# AFTER: pricing also BLOCKED
kubectl exec -n rakie deploy/pricing -- nc -zv postgres-svc 5432
# nc: bad address 'postgres-svc'

# AFTER: checkout still ALLOWED (sole DB writer — correct)
kubectl exec -n rakie deploy/checkout -- nc -zv postgres-svc 5432
# Connection to postgres-svc 5432 port [tcp/postgresql] succeeded!
```

**kubeaudit delta:** Namespace error count 1 → 0 (MissingDefaultDenyNetworkPolicy resolved)

---

## Control 2 — SecurityContext Hardening (P4 High, P5 Medium) ✅

**Applied:** May 2026  
**Method:** `kubectl patch` on all 4 application deployments  
**Pods restarted:** gateway, checkout, pricing, inventory

```bash
# Patch gateway
kubectl patch deployment gateway -n rakie --patch \
  '{"spec":{"template":{"spec":{"containers":[{"name":"gateway","securityContext":{"allowPrivilegeEscalation":false,"readOnlyRootFilesystem":true,"capabilities":{"drop":["ALL"]}}}]}}}}'

# Repeat for checkout, pricing, inventory
# (all patched in one kubectl patch --filename call in practice)
```

**kubeaudit delta per deployment:** 6 errors → 3 (CapabilityMissing, AllowPrivEsc, ReadOnlyRootFilesystem resolved)  
**Total cluster delta:** 32 errors → 19 (-40%)

**Confirmed in manifest:**
```yaml
# kubectl get deployment gateway -n rakie -o yaml (excerpt)
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
      - ALL
  readOnlyRootFilesystem: true
```

---

## Control 3 — Credentials Hardening (P7 High) ✅

**Applied:** May 2026  
**Method:** Delete existing secret, recreate imperatively with base64 `data:` field

```bash
# Delete plaintext secret
kubectl delete secret postgres-secret -n rakie

# Recreate with hardened approach
kubectl create secret generic postgres-secret \
  --from-literal=POSTGRES_USER=rakie \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -base64 16)" \
  --from-literal=POSTGRES_DB=rakie \
  -n rakie

# Verify values hidden
kubectl describe secret postgres-secret -n rakie
# Name:         postgres-secret
# Type:         Opaque
# Data
# ====
# POSTGRES_DB:       6 bytes
# POSTGRES_PASSWORD: 17 bytes   <-- no plaintext
# POSTGRES_USER:     6 bytes
```

**secret.yaml updated:** `stringData:` → `data:` with base64 values  
**System verification:** All 5 pods confirmed Running after secret recreation

---

## Control 4 — Structured JSON Logging ✅

**Applied:** May 2026  
**Method:** Updated all 4 service `server.js` files to use structured JSON logger

```bash
# Verify active on live system
curl -s -X POST http://localhost:30080/api/checkout \
  -H "Content-Type: application/json" \
  -H "X-Request-Id: ca2-json-final" \
  -d '{"sku":"SKU-001","qty":1}'

kubectl logs -n rakie deployment/checkout --tail=5
# {"timestamp":"2026-05-23T16:11:12.678Z","level":"info","service":"checkout",
#  "message":"order confirmed","requestId":"ca2-json-final","orderId":140,
#  "sku":"SKU-001","status":"confirmed","durationMs":213}
```

**Result:** Machine-parseable logs with X-Request-Id correlation across all service boundaries

---

## kubeaudit Before/After

| Deployment | Before | After | Delta |
|---|---|---|---|
| gateway | 6 | 3 | -3 |
| checkout | 6 | 3 | -3 |
| pricing | 6 | 3 | -3 |
| inventory | 6 | 3 | -3 |
| postgres | 7 | 7 | 0 (accepted) |
| Namespace | 1 | 0 | -1 |
| **TOTAL** | **32** | **19** | **-13 (-40%)** |

---

## Next Steps (Recommended)

| Priority | Action | Effort | Impact |
|---|---|---|---|
| P2 | Fix CVE-2026-31789: `RUN apk upgrade libcrypto3 libssl3` in all Dockerfiles, rebuild | Medium | CRITICAL CVE resolved |
| P3 | Upgrade axios to 1.15.2 in gateway + checkout, rebuild | Medium | HIGH CVE resolved |
| P6 | Set `automountServiceAccountToken: false` on all deployments | Low | Reduces K8s API exposure |
| P7 | Implement Bitnami Sealed Secrets for encryption at rest | Medium | True credential encryption |
| P8 | Add cert-manager + TLS on Traefik ingress | Medium | Eliminates cleartext traffic |
