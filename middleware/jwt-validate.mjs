/**
 * JWT Validation Middleware for CCRS Orchestrator
 *
 * Features:
 * - Validates JWT tokens (exp, iat, aud)
 * - Short-lived tokens (15-60 min configurable TTL)
 * - Token masking in logs (first 4 + last 4 only)
 * - Env-driven secrets (JWT_SECRET, JWT_AUDIENCE)
 * - Returns 401 on expired/invalid tokens
 *
 * Usage:
 *   import { validateJWT, jwtMiddleware, maskToken } from './middleware/jwt-validate.mjs';
 *
 *   // For HTTP routes:
 *   app.use(jwtMiddleware);
 *
 *   // For WebSocket upgrade:
 *   const token = url.searchParams.get('token');
 *   const result = validateJWT(token);
 *   if (!result.valid) { socket.destroy(); return; }
 */

import jwt from 'jsonwebtoken';

const JWT_SECRET = process.env.JWT_SECRET || '';
const JWT_AUDIENCE = process.env.JWT_AUDIENCE || 'ccrs-orchestrator';
const JWT_ENABLED = Boolean(JWT_SECRET);

/**
 * Mask token for safe logging (first 4 + last 4 chars)
 */
export function maskToken(token) {
  if (!token || typeof token !== 'string') return '[no-token]';
  if (token.length <= 8) return '***';
  return `${token.substring(0, 4)}...${token.substring(token.length - 4)}`;
}

/**
 * Validate JWT token
 * @param {string} token - JWT token string
 * @returns {Object} { valid: boolean, payload?: object, error?: string }
 */
export function validateJWT(token) {
  if (!JWT_ENABLED) {
    return { valid: true, payload: { bypass: true }, error: null };
  }

  if (!token || typeof token !== 'string') {
    return { valid: false, error: 'missing_token' };
  }

  try {
    const payload = jwt.verify(token, JWT_SECRET, {
      audience: JWT_AUDIENCE,
      algorithms: ['HS256', 'HS384', 'HS512'],
      maxAge: '60m' // Max token age: 60 minutes
    });

    // Additional validation: ensure exp and iat exist
    if (!payload.exp || !payload.iat) {
      return { valid: false, error: 'missing_exp_or_iat' };
    }

    // Check if token is expired (jwt.verify already does this, but double-check)
    const now = Math.floor(Date.now() / 1000);
    if (payload.exp < now) {
      return { valid: false, error: 'token_expired' };
    }

    // Check if issued-at is in the future (clock skew attack)
    if (payload.iat > now + 60) {
      return { valid: false, error: 'iat_future' };
    }

    return { valid: true, payload, error: null };
  } catch (err) {
    if (err.name === 'TokenExpiredError') {
      return { valid: false, error: 'token_expired' };
    }
    if (err.name === 'JsonWebTokenError') {
      return { valid: false, error: 'invalid_token' };
    }
    if (err.name === 'NotBeforeError') {
      return { valid: false, error: 'token_not_yet_valid' };
    }
    return { valid: false, error: err.message || 'validation_failed' };
  }
}

/**
 * Express middleware for JWT validation (HTTP routes)
 * Expects token in Authorization header: "Bearer <token>"
 */
export function jwtMiddleware(req, res, next) {
  if (!JWT_ENABLED) return next();

  const authHeader = req.headers.authorization || '';
  const token = authHeader.startsWith('Bearer ') ? authHeader.substring(7) : null;

  const result = validateJWT(token);

  if (!result.valid) {
    console.warn(`[JWT] Validation failed: ${result.error} (token: ${maskToken(token)})`);
    return res.status(401).json({
      error: 'unauthorized',
      message: result.error,
      hint: 'Provide a valid JWT in Authorization: Bearer <token>'
    });
  }

  // Attach payload to request for downstream use
  req.jwtPayload = result.payload;
  next();
}

/**
 * Generate a JWT token (for testing/admin use)
 * @param {Object} payload - Claims to include (e.g., { userId, role })
 * @param {string} expiresIn - Expiration time (e.g., '15m', '1h')
 * @returns {string} Signed JWT token
 */
export function generateJWT(payload = {}, expiresIn = '15m') {
  if (!JWT_SECRET) {
    throw new Error('JWT_SECRET not configured');
  }

  return jwt.sign(
    { ...payload, aud: JWT_AUDIENCE },
    JWT_SECRET,
    { expiresIn, algorithm: 'HS256' }
  );
}

// Export config for inspection
export const jwtConfig = {
  enabled: JWT_ENABLED,
  audience: JWT_AUDIENCE,
  hasSecret: Boolean(JWT_SECRET)
};
