// ═══════════════════════════════════════════════════════════════
// VISEME MAPPING & COARTICULATION ENGINE
// ═══════════════════════════════════════════════════════════════

/**
 * Standard viseme groups mapped to phonemes
 * These match the SVG groups in avatar.svg
 */
export const VISEME_MAP = {
  'MBP': ['m', 'b', 'p'],                    // Bilabial closure
  'AI': ['aa', 'ah', 'ay', 'ai'],            // Wide open
  'E': ['eh', 'ey', 'ih', 'iy', 'e'],        // Smile shape
  'O': ['ao', 'aw', 'oy', 'o'],              // Round open
  'U': ['uh', 'uw', 'u'],                    // Small round
  'FV': ['f', 'v'],                          // Labiodental
  'L': ['l', 'th', 'dh'],                    // Tongue up
  'rest': ['sil', 'sp', 'pau']               // Silence/pause
};

/**
 * Coarticulation parameters for natural mouth movement
 * All timing values in milliseconds
 */
export const COARTICULATION = {
  minHold: 60,          // Minimum time to hold a viseme
  maxHold: 180,         // Maximum time to hold a viseme
  crossfade: 40,        // Blend time between visemes
  labialBoost: 1.3,     // Hold time multiplier for MBP/FV
  tapMin: 30,           // Minimum for quick consonants (t, d, k, g)
  silenceGap: 100       // Time before returning to rest
};

/**
 * A/V sync constraints
 */
export const AV_SYNC = {
  jitterBuffer: 60,     // Client-side jitter buffer (ms)
  skewClamp: 80,        // Maximum allowed A/V skew (±ms)
  skewTarget: 40,       // Target A/V skew (ms)
  maxLatency: 200       // Maximum acceptable end-to-end latency (ms)
};

/**
 * Map phoneme to viseme group
 */
export function phonemeToViseme(phoneme) {
  if (!phoneme) return 'rest';
  
  const ph = phoneme.toLowerCase().trim();
  
  for (const [viseme, phonemes] of Object.entries(VISEME_MAP)) {
    if (phonemes.includes(ph)) {
      return viseme;
    }
  }
  
  return 'rest';
}

/**
 * Calculate hold time with coarticulation rules
 */
export function calculateHoldTime(viseme, previousViseme, timeSinceLast) {
  let hold = Math.min(
    COARTICULATION.maxHold,
    Math.max(COARTICULATION.minHold, timeSinceLast)
  );
  
  // Boost for labial sounds (more visible)
  if (['MBP', 'FV'].includes(viseme)) {
    hold *= COARTICULATION.labialBoost;
  }
  
  // Quick tap for similar visemes
  if (viseme === previousViseme) {
    hold = COARTICULATION.tapMin;
  }
  
  return Math.round(hold);
}

/**
 * Generate test viseme stream for validation
 * @param {number} durationMs - Test duration in milliseconds
 * @returns {Array} Array of {t, v} viseme events
 */
export function generateTestVisemeStream(durationMs = 5000) {
  const visemes = Object.keys(VISEME_MAP);
  const events = [];
  let t = 0;
  
  while (t * 1000 < durationMs) {
    // Cycle through all visemes with realistic timing
    const viseme = visemes[events.length % visemes.length];
    const hold = calculateHoldTime(viseme, events[events.length - 1]?.v, 140);
    
    events.push({
      type: 'viseme',
      t: t,
      v: viseme,
      hold: hold
    });
    
    t += hold / 1000;
  }
  
  return events;
}

/**
 * Validate A/V sync metrics
 * @param {Array<number>} skewSamples - Array of skew measurements in ms
 * @returns {Object} Validation result with pass/fail and statistics
 */
export function validateAVSync(skewSamples) {
  if (!skewSamples || skewSamples.length === 0) {
    return {
      valid: false,
      error: 'No samples collected'
    };
  }
  
  const mean = skewSamples.reduce((a, b) => a + b, 0) / skewSamples.length;
  const sorted = [...skewSamples].sort((a, b) => a - b);
  const p95 = sorted[Math.floor(sorted.length * 0.95)];
  const p99 = sorted[Math.floor(sorted.length * 0.99)];
  const max = Math.max(...skewSamples.map(Math.abs));
  
  const meanPass = Math.abs(mean) <= AV_SYNC.skewTarget;
  const p95Pass = Math.abs(p95) <= AV_SYNC.skewClamp;
  const maxPass = max <= AV_SYNC.skewClamp;
  
  return {
    valid: meanPass && p95Pass && maxPass,
    stats: {
      samples: skewSamples.length,
      mean: Math.round(mean * 100) / 100,
      p95: Math.round(p95 * 100) / 100,
      p99: Math.round(p99 * 100) / 100,
      max: Math.round(max * 100) / 100
    },
    checks: {
      meanSkew: { pass: meanPass, value: mean, limit: AV_SYNC.skewTarget },
      p95Skew: { pass: p95Pass, value: p95, limit: AV_SYNC.skewClamp },
      maxSkew: { pass: maxPass, value: max, limit: AV_SYNC.skewClamp }
    }
  };
}
