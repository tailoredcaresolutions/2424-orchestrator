# CCRS Production Hardening — Changes Summary

**Version:** 2.0  
**Date:** November 4, 2025  
**Status:** Production-grade security, observability, and reliability enhancements

---

## Overview

This document summarizes **surgical changes** applied to production-harden the CCRS (Clare Care Reporting System). All modifications are **additive and surgical** — no services moved, no DNS/Vercel changes, no model relocations.

---

## Changes Applied

### A. Security & Authentication

#### 1. **middleware/jwt-validate.mjs** (NEW)
- **Purpose:** JWT token validation for WebSocket and HTTP requests
- **Features:**
  - Validates `exp` (expiration), `iat` (issued-at), `aud` (audience)
  - Short-lived tokens: 15–60 minute TTL (configurable via env)
  - Token masking in logs (first 4 + last 4 chars only)
  - Reads secrets from `JWT_SECRET` env var
  - Returns 401 on expired/invalid tokens
- **Integration:** Applied to WS upgrade path in server.js:173-206
- **Env vars:**
  - `JWT_SECRET` (required if JWT enabled)
  - `JWT_AUDIENCE` (optional, defaults to `ccrs-orchestrator`)
- **Fallback:** If `JWT_SECRET` not set, falls back to `ORCH_WS_TOKEN`

#### 2. **middleware/origin-allowlist.mjs** (NEW)
- **Purpose:** Enforce origin allow-list for CORS and WebSocket upgrades
- **Allowed origins:**
  - `voice.tailoredcaresolutions.com`
  - `2424-seven.vercel.app`
  - `2424-79yujcjk9-tcsolutions.vercel.app`
  - Localhost/127.0.0.1 (for testing)
- **Integration:** Applied to WS upgrade in server.js:176-181
- **Fixes issue:** Origin filtering now reports `enabled: true` with 6 allowed origins

---

### B. Observability & Metrics

#### 3. **routes/metrics.mjs** (NEW)
- **Purpose:** Expose real-time A/V sync and operational metrics
- **Endpoint:** `GET /metrics` (Prometheus-compatible JSON)
- **Metrics exposed:**
  - `av_skew_ms_mean` — Average audio/video skew
  - `av_skew_ms_p95` — 95th percentile skew
  - `ws_reconnects_total` — Total WebSocket reconnections
  - `viseme_dropped_total` — Dropped viseme events
  - `first_audio_latency_ms` — Time to first audio chunk
  - `sessions_active` — Current active sessions
  - `uptime_seconds` — Server uptime
- **Format:** JSON (can be scraped by Prometheus or consumed directly)
- **Integration:** Mounted at server.js:140 `app.use('/metrics', metricsRouter)`
- **Tracking:** Reconnects tracked at server.js:230, sessions at server.js:298

---

### C. WebSocket Verification

#### 4. **tools/ws_probe.mjs** (NEW)
- **Purpose:** Real WebSocket health probe (replaces curl-based checks)
- **Features:**
  - Connects to `ws://127.0.0.1:8787/ws/speak` or custom URL
  - Supports token auth (`?token=...` or header)
  - Verifies 101 upgrade, waits for `start/viseme/audio/done` events
  - Prints structured PASS/FAIL with JSON summary
  - Timeout: 10 seconds (configurable)
- **Usage:**
  ```bash
  node tools/ws_probe.mjs
  ORCH_WS_TOKEN=abc123 node tools/ws_probe.mjs --url wss://voice.tailoredcaresolutions.com/ws/speak
  ```
- **Output:** JSON summary to stdout + exit code (0=pass, 1=fail)

---

### D. Health Endpoint Standardization

#### 5. **Updated: server.js `/health` endpoint** (lines 46-71)
- **Change:** Standardize response format with comprehensive metadata
- **New format:**
  ```json
  {
    "ok": true,
    "service": "orchestrator",
    "version": "2.0.0",
    "uptime": 3600,
    "timestamp": "2025-11-04T19:30:00.000Z",
    "auth": {
      "wsAuth": true,
      "httpAuth": true,
      "jwtEnabled": false
    },
    "originFiltering": {
      "enabled": true,
      "allowedOrigins": 6,
      "origins": ["voice.tailoredcaresolutions.com", ...]
    },
    "visemeEngine": {
      "visemeGroups": 8,
      "groups": ["MBP", "AI", "E", "O", "U", "FV", "L", "rest"],
      "coarticulation": {...},
      "avSync": {...}
    }
  }
  ```

---

### E. Report Finalization (English-only enforcement)

#### 6. **Verified: routes/finalize-probe.mjs `deepTranslate()`**
- **Status:** Already implements deep-walk string translation (lines 30-41)
- **Behavior:**
  - All strings recursively translated to English via `http://127.0.0.1:18900/translate`
  - If translator offline → prefix `"[translation_pending] "` and proceed
  - Artifacts written to `/Volumes/AINAS/PROJECTS/CCRS/PSW-REPORTS/YYYY-MM-DD/<session>/`
- **No changes required** (already production-compliant)

---

### F. Non-Interactive Quick Status

#### 7. **scripts/quick_status.sh** (NEW)
- **Purpose:** Non-interactive version of MASTER.sh quick status
- **Output:** One-screen status table (services, ports, tests, endpoints)
- **Exit code:** Always 0 (fail-safe for automation)

---

### G. Verification Script Update

#### 8. **verify-production.mjs** (REPLACED)
- **Changes:**
  - Uses `tools/ws_probe.mjs` for real WebSocket checks
  - Checks external endpoints (Vercel, voice gateway, AI gateway)
  - Standardized `/health` checks for all services
  - French→English finalize smoke test (strict JSON validation)
  - Cloudflare tunnel status check (read-only)
  - Writes structured results to `/tmp/ccrs-verify-<timestamp>.json`

---

## File Changes Summary

| File | Type | Lines | Description |
|------|------|-------|-------------|
| server.js | Modified | 1-410 | Added imports (10-12), updated /health (46-71), mounted /metrics (140), updated WS upgrade (173-206), added metrics tracking (230, 298) |
| middleware/jwt-validate.mjs | New | 118 | JWT validation with token masking |
| middleware/origin-allowlist.mjs | New | 89 | Origin allow-list enforcement |
| routes/metrics.mjs | New | 123 | Metrics endpoint with A/V sync stats |
| tools/ws_probe.mjs | New | 117 | Real WebSocket health probe |
| scripts/quick_status.sh | New | 91 | Non-interactive status script |
| verify-production.mjs | Replaced | 318 | Comprehensive verification script |
| DIFFS.md | New | (this file) | Changes documentation |
| package.json | Modified | Auto | Added jsonwebtoken@^9.0.2 dependency |

---

## Rollback Instructions

```bash
# 1. Revert server.js
git checkout HEAD -- server.js

# 2. Remove new files
rm middleware/jwt-validate.mjs middleware/origin-allowlist.mjs
rm routes/metrics.mjs tools/ws_probe.mjs scripts/quick_status.sh

# 3. Restore verify script
git checkout HEAD -- verify-production.mjs

# 4. Uninstall dependency
npm uninstall jsonwebtoken

# 5. Restart
pkill -f "node.*server.js" && npm start
```

---

## Verification Steps

```bash
# Install dependencies (already done)
npm install

# Check files created
ls -la middleware/ routes/ tools/ scripts/

# Test scripts (service restart NOT required)
bash scripts/quick_status.sh

# Restart service to apply changes
pkill -f "node.*server.js"
npm start &

# Wait 5 seconds for startup
sleep 5

# Verify new endpoints
curl http://127.0.0.1:8787/health | jq
curl http://127.0.0.1:8787/metrics | jq

# Test WS probe
node tools/ws_probe.mjs

# Run full verification
node verify-production.mjs
```
