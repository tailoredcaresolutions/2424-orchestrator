#!/usr/bin/env node
/**
 * WebSocket Health Probe for CCRS Orchestrator
 *
 * Real WebSocket client probe with structured PASS/FAIL reporting
 *
 * Usage:
 *   node tools/ws_probe.mjs
 *   node tools/ws_probe.mjs --url ws://127.0.0.1:8787/ws/speak
 *   ORCH_WS_TOKEN=abc node tools/ws_probe.mjs
 *   node tools/ws_probe.mjs --url wss://voice.tailoredcaresolutions.com/ws/speak --token abc123
 *
 * Exit codes:
 *   0 - PASS
 *   1 - FAIL
 */

import WebSocket from 'ws';

// Parse command-line arguments
const args = process.argv.slice(2);
const getArg = (flag) => {
  const idx = args.indexOf(flag);
  return idx >= 0 && idx + 1 < args.length ? args[idx + 1] : null;
};

const WS_URL = getArg('--url') || process.env.WS_URL || 'ws://127.0.0.1:8787/ws/speak';
const TOKEN = getArg('--token') || process.env.ORCH_WS_TOKEN || '';
const TIMEOUT_MS = parseInt(getArg('--timeout') || '10000', 10);

const results = {
  timestamp: new Date().toISOString(),
  url: WS_URL,
  authUsed: Boolean(TOKEN),
  status: 'UNKNOWN',
  checks: {
    connection: false,
    upgrade: false,
    startEvent: false,
    visemeEvent: false,
    doneEvent: false,
    sequencing: false
  },
  events: [],
  error: null,
  durationMs: 0
};

const startTime = Date.now();

function finish(status, error = null) {
  results.status = status;
  results.error = error;
  results.durationMs = Date.now() - startTime;

  // Print structured JSON result
  console.log(JSON.stringify(results, null, 2));

  process.exit(status === 'PASS' ? 0 : 1);
}

// Build WebSocket URL with token if provided
const wsUrl = TOKEN ? `${WS_URL}${WS_URL.includes('?') ? '&' : '?'}token=${TOKEN}` : WS_URL;

const ws = new WebSocket(wsUrl);

// Timeout handler
const timeoutHandle = setTimeout(() => {
  ws.terminate();
  finish('FAIL', `Timeout after ${TIMEOUT_MS}ms`);
}, TIMEOUT_MS);

ws.on('open', () => {
  results.checks.connection = true;
  results.checks.upgrade = true;

  // Send a test speak request
  const speakMsg = {
    type: 'speak',
    text: 'WebSocket probe test',
    language: 'en'
  };
  ws.send(JSON.stringify(speakMsg));
});

ws.on('message', (data) => {
  try {
    const event = JSON.parse(data.toString());
    results.events.push(event.type || 'unknown');

    // Check event types
    if (event.type === 'connected' || event.type === 'resumed' || event.type === 'start') {
      results.checks.startEvent = true;
    }

    if (event.type === 'viseme') {
      results.checks.visemeEvent = true;
    }

    if (event.type === 'done') {
      results.checks.doneEvent = true;

      // Success - all checks passed
      clearTimeout(timeoutHandle);
      ws.close();

      // Verify sequencing
      if (event.seq !== undefined) {
        results.checks.sequencing = true;
      }

      // Determine final status
      const allPassed = Object.values(results.checks).every(v => v === true);
      finish(allPassed ? 'PASS' : 'PARTIAL');
    }

    if (event.type === 'error') {
      clearTimeout(timeoutHandle);
      ws.close();
      finish('FAIL', `Server error: ${event.message || event.code}`);
    }
  } catch (err) {
    // Ignore parse errors (might be binary data)
  }
});

ws.on('error', (error) => {
  clearTimeout(timeoutHandle);
  finish('FAIL', `WebSocket error: ${error.message}`);
});

ws.on('close', (code, reason) => {
  clearTimeout(timeoutHandle);

  // If we haven't finished yet, this is an unexpected close
  if (results.status === 'UNKNOWN') {
    finish('FAIL', `Unexpected close: code=${code}, reason=${reason || 'none'}`);
  }
});
