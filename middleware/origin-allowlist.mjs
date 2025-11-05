/**
 * Origin Allow-List Middleware for CCRS Orchestrator
 *
 * Enforces origin filtering for:
 * - HTTP CORS requests
 * - WebSocket upgrade requests
 *
 * Allowed origins:
 * - voice.tailoredcaresolutions.com
 * - 2424-seven.vercel.app
 * - 2424-79yujcjk9-tcsolutions.vercel.app
 * - localhost / 127.0.0.1 (for testing)
 *
 * Usage:
 *   import { isOriginAllowed, originMiddleware } from './middleware/origin-allowlist.mjs';
 *
 *   // For HTTP routes:
 *   app.use(originMiddleware);
 *
 *   // For WebSocket upgrade:
 *   server.on('upgrade', (req, socket, head) => {
 *     if (!isOriginAllowed(req)) {
 *       socket.destroy(); return;
 *     }
 *     // ... continue upgrade
 *   });
 */

const ALLOWED_ORIGINS = [
  'voice.tailoredcaresolutions.com',
  '2424-seven.vercel.app',
  '*.vercel.app', // Allow all Vercel preview deployments
  'localhost',
  '127.0.0.1',
  '::1' // IPv6 localhost
];

// Override from environment if set
const ENV_ORIGINS = (process.env.ALLOWED_ORIGINS || '').split(',')
  .map(o => o.trim())
  .filter(Boolean);

const ORIGINS_LIST = ENV_ORIGINS.length > 0 ? ENV_ORIGINS : ALLOWED_ORIGINS;

/**
 * Check if request origin is allowed
 * @param {Object} req - Express request or HTTP upgrade request
 * @returns {boolean} true if origin is allowed or no origin header present
 */
export function isOriginAllowed(req) {
  const origin = (req.headers.origin || '').toLowerCase();
  const host = (req.headers.host || '').toLowerCase();

  // If no origin header, allow (same-origin or non-browser request)
  if (!origin) return true;

  // Extract hostname from origin (strip protocol)
  const originHost = origin.replace(/^https?:\/\//, '');

  // Check against allow-list (case-insensitive substring match + wildcard support)
  for (const allowed of ORIGINS_LIST) {
    const allowedLower = allowed.toLowerCase();

    // Wildcard pattern matching (e.g., "*.vercel.app")
    if (allowedLower.startsWith('*.')) {
      const domain = allowedLower.substring(2); // Remove "*."
      if (originHost.endsWith(domain) || host.endsWith(domain)) {
        return true;
      }
    }

    // Exact match or substring match
    if (
      originHost === allowedLower ||
      host === allowedLower ||
      origin.includes(allowedLower) ||
      host.includes(allowedLower) ||
      origin === `http://${allowedLower}` ||
      origin === `https://${allowedLower}`
    ) {
      return true;
    }
  }

  return false;
}

/**
 * Express middleware for HTTP origin filtering
 * Sets CORS headers if origin is allowed, otherwise returns 403
 */
export function originMiddleware(req, res, next) {
  const origin = req.headers.origin;

  if (origin && !isOriginAllowed(req)) {
    console.warn(`[Origin] Rejected HTTP request from unauthorized origin: ${origin}`);
    return res.status(403).json({
      error: 'forbidden',
      message: 'Origin not allowed',
      hint: 'Contact administrator to add your origin to the allow-list'
    });
  }

  // Set CORS headers if origin is present and allowed
  if (origin && isOriginAllowed(req)) {
    res.setHeader('Access-Control-Allow-Origin', origin);
    res.setHeader('Access-Control-Allow-Credentials', 'true');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, DELETE, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
  }

  // Handle preflight requests
  if (req.method === 'OPTIONS') {
    return res.status(204).end();
  }

  next();
}

/**
 * Get list of allowed origins (for inspection/logging)
 */
export function getAllowedOrigins() {
  return ORIGINS_LIST;
}

// Export config for health endpoint reporting
export const originConfig = {
  enabled: true,
  allowedOrigins: ORIGINS_LIST.length,
  origins: ORIGINS_LIST
};
