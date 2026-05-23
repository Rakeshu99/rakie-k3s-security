# Gateway Service Dockerfile
# Node.js entry point — routes all external traffic to checkout
# 
# Security notes:
#   - Non-root user (UID 1000) — satisfies kubeaudit runAsNonRoot
#   - No SUID binaries in node:20-alpine
#
# CVE remediation (apply when rebuilding):
#   RUN apk upgrade --no-cache libcrypto3 libssl3
#   Fixes: CVE-2026-31789 (OpenSSL heap overflow, CVSS 9.8)

FROM node:20-alpine

# CVE-2026-31789 fix — uncomment to remediate OpenSSL CRITICAL
# RUN apk upgrade --no-cache libcrypto3 libssl3

WORKDIR /app

COPY package*.json ./
RUN npm ci --only=production

COPY . .

# Run as non-root — UID 1000
RUN addgroup -S appgroup && adduser -S appuser -G appgroup -u 1000
USER appuser

EXPOSE 3000

CMD ["node", "server.js"]
