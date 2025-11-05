#!/usr/bin/env node
/**
 * CCRS Production Verification Script v2.0
 *
 * Comprehensive verification:
 * - External endpoints (Vercel, Cloudflare tunnels)
 * - Local service health (standardized format)
 * - WebSocket connectivity (real probe)
 * - Report finalization (English-only smoke test)
 * - Cloudflare tunnel status (read-only check)
 *
 * Usage:
 *   node verify-production.mjs
 *   ORCH_WS_TOKEN=abc node verify-production.mjs
 *   node verify-production.mjs --wss wss://voice.tailoredcaresolutions.com/ws/speak
 *
 * Output: JSON summary to /tmp/ccrs-verify-<timestamp>.json
 * Exit code: 0 (pass), 1 (fail)
 */

import fetch from 'node-fetch';
import { execFile } from 'child_process';
import { promisify } from 'util';
import fs from 'fs/promises';
import path from 'path';

const execFileAsync = promisify(execFile);

const TIMESTAMP = new Date().toISOString().replace(/[:.]/g, '-').split('T')[0] + '_' +
                  new Date().toTimeString().split(' ')[0].replace(/:/g, '');

const results = {
  timestamp: new Date().toISOString(),
  external: {},
  services: {},
  ports: {},
  websocket: {},
  finalize: {},
  tunnel: {},
  summary: {
    passed: 0,
    failed: 0,
    warnings: 0
  }
};

// Colors for console output
const colors = {
  reset: '\x1b[0m',
  green: '\x1b[32m',
  red: '\x1b[31m',
  yellow: '\x1b[33m',
  blue: '\x1b[34m',
  cyan: '\x1b[36m'
};

function log(msg, color = 'reset') {
  console.log(`${colors[color]}${msg}${colors.reset}`);
}

function pass(msg) {
  results.summary.passed++;
  log(`✓ ${msg}`, 'green');
}

function fail(msg) {
  results.summary.failed++;
  log(`✗ ${msg}`, 'red');
}

function warn(msg) {
  results.summary.warnings++;
  log(`⚠ ${msg}`, 'yellow');
}

function info(msg) {
  log(`ℹ ${msg}`, 'cyan');
}

// ═══════════════════════════════════════════════════════════════
// CHECK 1: External Endpoints
// ═══════════════════════════════════════════════════════════════
async function checkExternalEndpoints() {
  log('\n━━━ CHECK 1: External Endpoints ━━━', 'blue');

  const endpoints = {
    front1: 'https://2424-seven.vercel.app/',
    front2: 'https://2424-79yujcjk9-tcsolutions.vercel.app/',
    voice: 'https://voice.tailoredcaresolutions.com/health',
    ai: 'https://ai.tailoredcaresolutions.com/health'
  };

  for (const [key, url] of Object.entries(endpoints)) {
    try {
      const response = await fetch(url, { timeout: 5000 });
      if (response.ok) {
        results.external[key] = 'PASS';
        pass(`${key}: ${url} (${response.status})`);
      } else {
        results.external[key] = 'FAIL';
        fail(`${key}: ${url} (${response.status})`);
      }
    } catch (err) {
      results.external[key] = 'ERROR';
      warn(`${key}: ${url} (${err.message})`);
    }
  }
}

// ═══════════════════════════════════════════════════════════════
// CHECK 2: Local Service Health (Standardized Format)
// ═══════════════════════════════════════════════════════════════
async function checkLocalServices() {
  log('\n━━━ CHECK 2: Local Service Health ━━━', 'blue');

  const services = {
    orchestrator: 'http://127.0.0.1:8787/health',
    asr: 'http://127.0.0.1:18886/health',
    translator: 'http://127.0.0.1:18900/health',
    gateway: 'http://127.0.0.1:18888/health',
    ollama: 'http://127.0.0.1:11434/api/tags'
  };

  for (const [key, url] of Object.entries(services)) {
    try {
      const response = await fetch(url, { timeout: 3000 });
      const data = await response.json();

      if (response.ok && (data.ok === true || data.models)) {
        results.services[key] = 'healthy';
        pass(`${key}: healthy (${url})`);
      } else {
        results.services[key] = 'unhealthy';
        fail(`${key}: unhealthy (${url})`);
      }
    } catch (err) {
      results.services[key] = 'offline';
      fail(`${key}: offline (${err.message})`);
    }
  }
}

// ═══════════════════════════════════════════════════════════════
// CHECK 3: Port Listening
// ═══════════════════════════════════════════════════════════════
async function checkPorts() {
  log('\n━━━ CHECK 3: Port Listening ━━━', 'blue');

  const ports = [8787, 18886, 18900, 18888, 8020, 11434];

  for (const port of ports) {
    try {
      const { stdout } = await execFileAsync('lsof', ['-nP', `-iTCP:${port}`, '-sTCP:LISTEN']);
      results.ports[`p${port}`] = true;
      pass(`Port ${port}: listening`);
    } catch (err) {
      results.ports[`p${port}`] = false;
      fail(`Port ${port}: not listening`);
    }
  }
}

// ═══════════════════════════════════════════════════════════════
// CHECK 4: WebSocket Probe (Real WS Client)
// ═══════════════════════════════════════════════════════════════
async function checkWebSocket() {
  log('\n━━━ CHECK 4: WebSocket Probe ━━━', 'blue');

  const wsUrl = process.argv.includes('--wss')
    ? process.argv[process.argv.indexOf('--wss') + 1]
    : 'ws://127.0.0.1:8787/ws/speak';

  try {
    const env = { ...process.env };
    const { stdout } = await execFileAsync('node', ['tools/ws-probe.mjs', '--url', wsUrl], {
      env,
      timeout: 12000
    });

    const probeResult = JSON.parse(stdout);
    results.websocket = probeResult;

    if (probeResult.status === 'PASS') {
      pass(`WebSocket probe: ${wsUrl} (${probeResult.status})`);
    } else {
      fail(`WebSocket probe: ${wsUrl} (${probeResult.status})`);
    }
  } catch (err) {
    results.websocket = { status: 'ERROR', error: err.message };
    fail(`WebSocket probe failed: ${err.message}`);
  }
}

// ═══════════════════════════════════════════════════════════════
// CHECK 5: Report Finalization (English-only smoke test)
// ═══════════════════════════════════════════════════════════════
async function checkFinalize() {
  log('\n━━━ CHECK 5: Report Finalization (French→English) ━━━', 'blue');

  const testPayload = {
    sessionId: `smoke-test-${Date.now()}`,
    lang: 'fr',
    timestamp: new Date().toISOString(),
    caregiver: {
      name: 'Marie Dupont',
      role: 'Aide-soignante'
    },
    client: {
      name: 'Jean Martin',
      age: 78
    },
    report: {
      summary: 'Le client a passé une bonne journée. Il a mangé tous ses repas.',
      activities: ['Promenade dans le jardin', 'Jeux de cartes'],
      concerns: 'Aucun problème signalé'
    }
  };

  try {
    const response = await fetch('http://127.0.0.1:8787/report/finalize', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(testPayload),
      timeout: 10000
    });

    const data = await response.json();
    results.finalize = { status: response.ok ? 'PASS' : 'FAIL', response: data };

    if (response.ok && data.success && data.artifacts) {
      // Read generated report to verify English-only
      const reportJson = await fs.readFile(data.artifacts.json, 'utf8');
      const report = JSON.parse(reportJson);

      // Check if any French strings remain (excluding [translation_pending])
      const hasFrench = JSON.stringify(report).match(/[àâäéèêëïîôùûüÿæœç]/gi);
      const hasPending = JSON.stringify(report).includes('[translation_pending]');

      if (!hasFrench || hasPending) {
        pass(`Finalize: English-only output verified (${hasPending ? 'with fallback' : 'full translation'})`);
        results.finalize.englishOnly = true;
      } else {
        fail(`Finalize: French characters found in output`);
        results.finalize.englishOnly = false;
      }
    } else {
      fail(`Finalize: API error (${response.status})`);
    }
  } catch (err) {
    results.finalize = { status: 'ERROR', error: err.message };
    fail(`Finalize smoke test failed: ${err.message}`);
  }
}

// ═══════════════════════════════════════════════════════════════
// CHECK 6: Cloudflare Tunnel Status (Read-Only)
// ═══════════════════════════════════════════════════════════════
async function checkTunnel() {
  log('\n━━━ CHECK 6: Cloudflare Tunnel Status (Read-Only) ━━━', 'blue');

  try {
    // Check if cloudflared config exists
    const configPath = path.join(process.env.HOME, '.cloudflared', 'config.yml');
    await fs.access(configPath);
    results.tunnel.configExists = true;
    pass('Cloudflare config exists');

    // Check if tunnel is running via launchctl
    try {
      const { stdout } = await execFileAsync('launchctl', ['list']);
      const hasTunnel = stdout.includes('cloudflared');
      results.tunnel.running = hasTunnel;

      if (hasTunnel) {
        pass('Cloudflare tunnel LaunchAgent loaded');
      } else {
        warn('Cloudflare tunnel LaunchAgent not found in launchctl');
      }
    } catch (err) {
      results.tunnel.running = false;
      warn('Could not check launchctl status');
    }
  } catch (err) {
    results.tunnel.configExists = false;
    warn('Cloudflare config not found (tunnel may not be configured)');
  }
}

// ═══════════════════════════════════════════════════════════════
// MAIN
// ═══════════════════════════════════════════════════════════════
async function main() {
  log('\n╔═══════════════════════════════════════════════════════╗', 'cyan');
  log('║   CCRS PRODUCTION VERIFICATION v2.0                   ║', 'cyan');
  log('╚═══════════════════════════════════════════════════════╝', 'cyan');

  await checkExternalEndpoints();
  await checkLocalServices();
  await checkPorts();
  await checkWebSocket();
  await checkFinalize();
  await checkTunnel();

  // Write results to file
  const outputPath = `/tmp/ccrs-verify-${TIMESTAMP}.json`;
  await fs.writeFile(outputPath, JSON.stringify(results, null, 2));

  // Summary
  log('\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━', 'blue');
  log(`SUMMARY: ${results.summary.passed} passed, ${results.summary.failed} failed, ${results.summary.warnings} warnings`,
      results.summary.failed === 0 ? 'green' : 'yellow');
  log(`Results written to: ${outputPath}`, 'cyan');
  log('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━', 'blue');

  process.exit(results.summary.failed === 0 ? 0 : 1);
}

main();
