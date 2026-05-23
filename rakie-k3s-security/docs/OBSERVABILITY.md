# Observability — Logging, Monitoring & Failure Diagnosis

---

## Overview

Two layers of observability were implemented:

1. **Structured JSON logging** on all 4 application services — enables X-Request-Id correlation across service boundaries without a service mesh
2. **Prometheus + Grafana** via kube-prometheus-stack — 13 ServiceMonitors, 35 PrometheusRules, 3 dashboards covering namespace, node, and cluster metrics

Together these provide the metrics and log correlation needed to explain system behaviour under both normal and failure conditions.

---

## Structured JSON Logging

### Log Format

Every request produces a JSON line to stdout:

```json
{
  "timestamp": "2026-05-23T16:11:12.678Z",
  "level": "info",
  "service": "checkout",
  "message": "order confirmed",
  "requestId": "ca2-json-final",
  "method": "POST",
  "path": "/checkout",
  "sku": "SKU-001",
  "orderId": 140,
  "unitPrice": 29.99,
  "total": 29.99,
  "status": "confirmed",
  "durationMs": 213
}
```

Error log (dependency failure):
```json
{
  "timestamp": "2026-05-23T16:11:35.443Z",
  "level": "error",
  "service": "checkout",
  "message": "inventory-svc ECONNREFUSED",
  "requestId": "ca2-obs-1",
  "upstream": "inventory-svc",
  "errorCode": "ECONNREFUSED",
  "status": 503,
  "durationMs": 5012
}
```

### Why X-Request-Id Matters

Without X-Request-Id, diagnosing failures under concurrent load requires timestamp correlation — unreliable when multiple requests overlap. With X-Request-Id:

```bash
# Find all logs for a specific failed request
kubectl logs -n rakie deploy/gateway | grep "ca2-obs-1"
kubectl logs -n rakie deploy/checkout | grep "ca2-obs-1"
# Both logs show exactly the same requestId — instant correlation
```

---

## Prometheus + Grafana Installation

```bash
# Add Helm repo
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

# Create namespace
kubectl create namespace monitoring

# Install stack
helm install monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --set grafana.service.type=NodePort \
  --set grafana.service.nodePort=32000

# Verify all 6 pods running
kubectl get pods -n monitoring
# prometheus-xxx     1/1 Running
# grafana-xxx        1/1 Running
# alertmanager-xxx   1/1 Running
# kube-state-xxx     1/1 Running
# node-exporter-xxx  1/1 Running
# operator-xxx       1/1 Running
```

**Access Grafana:** `http://<node-ip>:32000` (default credentials: admin/prom-operator)

**Active after install:**
- 13 ServiceMonitors (cluster, node, API server, etc.)
- 35 PrometheusRules (alert conditions)
- Pre-built dashboards for Kubernetes namespace, node exporter, cluster overview

---

## Failure Diagnosis Scenario — Inventory Service Down

### Setup
```bash
# Simulate inventory failure
kubectl scale deployment inventory --replicas=0 -n rakie

# Send 5 requests through the system
for i in $(seq 1 5); do
  curl -s -X POST http://localhost:30080/api/checkout \
    -H "Content-Type: application/json" \
    -H "X-Request-Id: ca2-obs-$i" \
    -d '{"sku":"SKU-001","qty":1}' | jq .
done
```

### State 1 — Healthy Baseline
```bash
kubectl logs -n rakie deploy/gateway --tail=5
# {"level":"info","service":"gateway","message":"POST /api/checkout success","requestId":"ca2-healthy","status":200,"durationMs":1494}

kubectl logs -n rakie deploy/checkout --tail=5
# {"level":"info","service":"checkout","message":"order confirmed","requestId":"ca2-healthy","orderId":140,"durationMs":213}
```
All services respond within timeout thresholds. X-Request-Id traces end-to-end.

### State 2 — Failure Induced
```bash
kubectl get pods -n rakie
# inventory-xxx   0/0   Terminating   # <-- scaled to zero

curl -X POST http://localhost:30080/api/checkout -H "X-Request-Id: ca2-obs-1" ...
# {"error":"dependency service unavailable","requestId":"ca2-obs-1","status":503}
```

**Diagnosis using X-Request-Id:**
```bash
# Step 1: Gateway shows 503
kubectl logs -n rakie deploy/gateway | grep "ca2-obs-1"
# {"level":"error","message":"upstream 503","requestId":"ca2-obs-1","upstream":"checkout"}

# Step 2: Checkout shows root cause
kubectl logs -n rakie deploy/checkout | grep "ca2-obs-1"
# {"level":"error","message":"ECONNREFUSED inventory-svc:3003","requestId":"ca2-obs-1","errorCode":"ECONNREFUSED","durationMs":5003}

# Step 3: Confirm pod state
kubectl get pods -n rakie | grep inventory
# (no Running pods)

# Root cause: inventory pod unavailable
# Time to diagnosis: < 60 seconds
```

### State 3 — Recovery
```bash
kubectl scale deployment inventory --replicas=1 -n rakie

# Wait ~15 seconds
kubectl get pods -n rakie
# All 5 pods: 1/1 Running

# Verify recovery
curl -X POST http://localhost:30080/api/checkout -H "X-Request-Id: ca2-recover-1" ...
# {"status":"confirmed","orderId":141,...}
```

JSON logs immediately show `durationMs` back within normal range, no `level:error` entries.

---

## Alert Rules

Key alert configured (from 35 PrometheusRules active):
```yaml
# Pod readiness alert — fires after 60s of pod not ready
alert: KubePodNotReady
expr: kube_pod_status_ready{condition="true"} == 0
for: 1m
labels:
  severity: warning
annotations:
  summary: "Pod {{ $labels.pod }} not ready in {{ $labels.namespace }}"
```

---

## Grafana Dashboards

| Dashboard | Key Metrics |
|---|---|
| Kubernetes / Namespace (rakie) | CPU 13.8%, Memory 24.4%, per-pod CPU quota |
| Node Exporter | Host CPU 40-80%, Memory 71.0%, Disk 12.5GB/21GB |
| Kubernetes / Cluster | All namespaces: keda, kube-system, monitoring, rakie — Cluster CPU 28.7% |

Dashboard JSON exports available in `monitoring/grafana/`.
