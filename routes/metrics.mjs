/**
 * Metrics Endpoint for CCRS Orchestrator
 *
 * Exposes real-time operational metrics:
 * - A/V sync statistics (mean, p95)
 * - WebSocket reconnections
 * - Viseme drop rate
 * - First-audio latency
 * - Active sessions
 * - System uptime
 *
 * Endpoint: GET /metrics
 * Format: JSON (Prometheus-compatible labels)
 *
 * Usage:
 *   import { metricsRouter, recordAVSkew, recordReconnect } from './routes/metrics.mjs';
 *   app.use('/metrics', metricsRouter);
 *
 *   // Record metrics in your code:
 *   recordAVSkew(skewMs);
 *   recordReconnect();
 *   recordVisemeDropped();
 *   recordFirstAudioLatency(latencyMs);
 */

import express from 'express';

const router = express.Router();

// In-memory metrics storage
const metrics = {
  av_skew_samples: [], // Rolling window of skew samples (ms)
  ws_reconnects_total: 0,
  viseme_dropped_total: 0,
  first_audio_latencies: [], // Rolling window of first-audio latencies (ms)
  sessions_active: 0,
  uptime_start: Date.now()
};

const MAX_SAMPLES = 1000; // Keep last 1000 samples for percentile calculation

/**
 * Record A/V skew sample
 */
export function recordAVSkew(skewMs) {
  metrics.av_skew_samples.push(skewMs);
  if (metrics.av_skew_samples.length > MAX_SAMPLES) {
    metrics.av_skew_samples.shift();
  }
}

/**
 * Record WebSocket reconnect
 */
export function recordReconnect() {
  metrics.ws_reconnects_total++;
}

/**
 * Record dropped viseme event
 */
export function recordVisemeDropped() {
  metrics.viseme_dropped_total++;
}

/**
 * Record first-audio latency
 */
export function recordFirstAudioLatency(latencyMs) {
  metrics.first_audio_latencies.push(latencyMs);
  if (metrics.first_audio_latencies.length > MAX_SAMPLES) {
    metrics.first_audio_latencies.shift();
  }
}

/**
 * Update active session count
 */
export function setActiveSessions(count) {
  metrics.sessions_active = count;
}

/**
 * Calculate percentile from sorted array
 */
function percentile(arr, p) {
  if (arr.length === 0) return 0;
  const sorted = [...arr].sort((a, b) => a - b);
  const idx = Math.ceil((p / 100) * sorted.length) - 1;
  return sorted[Math.max(0, idx)];
}

/**
 * Calculate mean from array
 */
function mean(arr) {
  if (arr.length === 0) return 0;
  return arr.reduce((a, b) => a + b, 0) / arr.length;
}

/**
 * GET /metrics - Return current metrics
 */
router.get('/', (req, res) => {
  const uptimeSeconds = Math.floor((Date.now() - metrics.uptime_start) / 1000);

  const response = {
    timestamp: new Date().toISOString(),
    uptime_seconds: uptimeSeconds,

    // A/V sync metrics
    av_sync: {
      av_skew_ms_mean: mean(metrics.av_skew_samples).toFixed(2),
      av_skew_ms_p95: percentile(metrics.av_skew_samples, 95).toFixed(2),
      samples: metrics.av_skew_samples.length
    },

    // WebSocket metrics
    websocket: {
      ws_reconnects_total: metrics.ws_reconnects_total,
      sessions_active: metrics.sessions_active
    },

    // Viseme metrics
    viseme: {
      viseme_dropped_total: metrics.viseme_dropped_total
    },

    // Latency metrics
    latency: {
      first_audio_latency_ms: mean(metrics.first_audio_latencies).toFixed(2),
      first_audio_latency_p95: percentile(metrics.first_audio_latencies, 95).toFixed(2),
      samples: metrics.first_audio_latencies.length
    }
  };

  res.json(response);
});

/**
 * GET /metrics/reset - Reset all metrics (for testing)
 */
router.post('/reset', (req, res) => {
  metrics.av_skew_samples = [];
  metrics.ws_reconnects_total = 0;
  metrics.viseme_dropped_total = 0;
  metrics.first_audio_latencies = [];
  metrics.sessions_active = 0;
  metrics.uptime_start = Date.now();

  res.json({ success: true, message: 'Metrics reset' });
});

export { router as metricsRouter };
