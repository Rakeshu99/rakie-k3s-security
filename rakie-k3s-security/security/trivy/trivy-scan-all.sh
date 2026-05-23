#!/usr/bin/env bash
# trivy-scan-all.sh — Run Trivy against all 4 rakie images
#
# USAGE:
#   ./security/trivy/trivy-scan-all.sh [image-tag]
#
# REQUIREMENTS:
#   trivy v0.70.0+  (https://trivy.dev)
#
# OUTPUT:
#   security/trivy/results/<image>-scan.txt  — full output
#   security/trivy/results/summary.txt       — aggregate summary

set -euo pipefail

TAG="${1:-latest}"
RESULTS_DIR="security/trivy/results"
mkdir -p "$RESULTS_DIR"

IMAGES=(
  "rakie-gateway"
  "rakie-checkout"
  "rakie-pricing"
  "rakie-inventory"
)

echo "🔍 Trivy Container Scan — Rakie E-Commerce"
echo "Tag: $TAG"
echo "─────────────────────────────────────────"
echo ""

SUMMARY_FILE="$RESULTS_DIR/summary.txt"
echo "Trivy Scan Summary — $(date -u)" > "$SUMMARY_FILE"
echo "─────────────────────────────────" >> "$SUMMARY_FILE"

for IMAGE in "${IMAGES[@]}"; do
  echo "Scanning $IMAGE:$TAG ..."
  
  OUTPUT_FILE="$RESULTS_DIR/${IMAGE}-scan.txt"
  
  # Full scan output
  trivy image \
    --severity CRITICAL,HIGH \
    --format table \
    --output "$OUTPUT_FILE" \
    "$IMAGE:$TAG" 2>&1 || true
  
  # Count findings
  CRITICAL=$(grep -c "CRITICAL" "$OUTPUT_FILE" 2>/dev/null || echo "0")
  HIGH=$(grep -c "HIGH" "$OUTPUT_FILE" 2>/dev/null || echo "0")
  
  echo "  CRITICAL: $CRITICAL | HIGH: $HIGH"
  echo "$IMAGE: CRITICAL=$CRITICAL HIGH=$HIGH" >> "$SUMMARY_FILE"
done

echo ""
echo "─────────────────────────────────────────"
echo "Full results: $RESULTS_DIR/"
echo "Summary:      $SUMMARY_FILE"
echo ""
echo "CVE Remediation:"
echo "  CVE-2026-31789 (OpenSSL, CVSS 9.8): Add to Dockerfiles:"
echo "    RUN apk upgrade --no-cache libcrypto3 libssl3"
echo ""
echo "  CVE-2026-42033 (axios, CVSS 8.1): In gateway + checkout:"
echo "    npm install axios@1.15.2"
