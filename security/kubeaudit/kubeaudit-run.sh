#!/usr/bin/env bash
# kubeaudit-run.sh — Run kubeaudit against live cluster and manifests
#
# USAGE:
#   ./security/kubeaudit/kubeaudit-run.sh [live|manifest|all]
#
# REQUIREMENTS:
#   kubeaudit v0.22.2+ (https://github.com/Shopify/kubeaudit)
#   kubectl configured with cluster access

MODE="${1:-all}"
RESULTS_DIR="security/kubeaudit/results"
mkdir -p "$RESULTS_DIR"

echo "🔍 kubeaudit Kubernetes Posture Review"
echo "Mode: $MODE"
echo "─────────────────────────────────────"

if [[ "$MODE" == "live" || "$MODE" == "all" ]]; then
  echo ""
  echo "LIVE CLUSTER AUDIT (namespace: rakie)"
  echo "─────────────────────────────────────"
  kubeaudit all \
    --namespace rakie \
    2>&1 | tee "$RESULTS_DIR/live-audit.txt"
  
  ERRORS=$(grep -c "^ERRO" "$RESULTS_DIR/live-audit.txt" 2>/dev/null || echo "0")
  WARNINGS=$(grep -c "^WARN" "$RESULTS_DIR/live-audit.txt" 2>/dev/null || echo "0")
  echo ""
  echo "Live cluster: $ERRORS errors, $WARNINGS warnings"
fi

if [[ "$MODE" == "manifest" || "$MODE" == "all" ]]; then
  echo ""
  echo "MANIFEST AUDIT (k8s/securitycontext/)"
  echo "─────────────────────────────────────"
  kubeaudit all \
    -f k8s/securitycontext/securitycontext-all-deployments.yaml \
    2>&1 | tee "$RESULTS_DIR/manifest-audit.txt"
fi

echo ""
echo "Results saved to: $RESULTS_DIR/"
echo ""
echo "Target state: 19 errors (from baseline 32)"
echo "  Resolved: CapabilityMissing, AllowPrivEsc, ReadOnlyRootFilesystem, NetworkPolicy"
echo "  Accepted: postgres UID 999 exception (data directory requirement)"
echo "  Remaining: AppArmorMissing, SeccompMissing (node-level profiles required)"
