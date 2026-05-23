/**
 * Structured JSON Logger
 * 
 * Used by all 4 application services: gateway, checkout, pricing, inventory
 * 
 * Output format:
 * {
 *   "timestamp": "2026-05-23T16:11:12.678Z",
 *   "level": "info",
 *   "service": "checkout",
 *   "message": "order confirmed",
 *   "requestId": "ca2-json-final",
 *   "method": "POST",
 *   "path": "/checkout",
 *   "status": 200,
 *   "durationMs": 213
 * }
 * 
 * Benefits:
 *   - Machine-parseable: compatible with Loki, Elasticsearch, CloudWatch
 *   - X-Request-Id correlation across all service boundaries
 *   - durationMs enables latency tracking per upstream call
 *   - level:error with errorCode enables automated alerting
 */

'use strict';

const SERVICE_NAME = process.env.SERVICE_NAME || 'unknown';

/**
 * Core log emitter — always writes to stdout as single-line JSON
 */
function log(level, message, fields = {}) {
  const entry = {
    timestamp: new Date().toISOString(),
    level,
    service: SERVICE_NAME,
    message,
    ...fields,
  };
  process.stdout.write(JSON.stringify(entry) + '\n');
}

/**
 * Log an incoming HTTP request
 * @param {string} requestId - X-Request-Id header value
 * @param {string} method    - HTTP method
 * @param {string} path      - Request path
 * @param {object} extra     - Additional fields (sku, qty, etc.)
 */
function logRequest(requestId, method, path, extra = {}) {
  log('info', `${method} ${path} received`, { requestId, method, path, ...extra });
}

/**
 * Log a successful response
 * @param {string} requestId - X-Request-Id for correlation
 * @param {number} status    - HTTP status code
 * @param {number} durationMs - Request duration in milliseconds
 * @param {object} extra     - Additional fields (orderId, total, etc.)
 */
function logResponse(requestId, status, durationMs, extra = {}) {
  log('info', `${status} response`, { requestId, status, durationMs, ...extra });
}

/**
 * Log a call to an upstream service
 * @param {string} requestId - X-Request-Id to propagate
 * @param {string} upstream  - Name of upstream service
 * @param {string} action    - What was requested
 */
function logUpstreamCall(requestId, upstream, action) {
  log('info', `calling ${upstream}`, { requestId, upstream, message: action });
}

/**
 * Log an upstream service response
 */
function logUpstreamResponse(requestId, upstream, fields = {}) {
  log('info', `${upstream} responded`, { requestId, upstream, ...fields });
}

/**
 * Log an error (upstream failure, DB error, timeout, etc.)
 * @param {string} requestId - X-Request-Id for correlation
 * @param {string} message   - Human-readable error summary
 * @param {object} extra     - errorCode, upstream, status, durationMs
 */
function logError(requestId, message, extra = {}) {
  log('error', message, { requestId, ...extra });
}

module.exports = {
  log,
  logRequest,
  logResponse,
  logUpstreamCall,
  logUpstreamResponse,
  logError,
};
