import WebSocket from 'ws';

const TOKEN = '18275eabe6cd1c422b4b7fd5035ac5f3';
const WS_URL = `ws://127.0.0.1:8787/ws/speak?token=${TOKEN}`;

const ws = new WebSocket(WS_URL);

let gotViseme = false;
let gotAudio = false;
let visemeCount = 0;

ws.on('open', () => {
  console.log('[WS] Connected');
  ws.send(JSON.stringify({
    type: 'speak',
    text: 'Hello test',
    language: 'en'
  }));
});

ws.on('message', (data) => {
  try {
    const msg = JSON.parse(data.toString());
    if (msg.type === 'viseme') {
      gotViseme = true;
      visemeCount++;
      if (visemeCount === 1) {
        console.log('[WS] First viseme:', JSON.stringify(msg));
      }
    }
    if (msg.type === 'audio') {
      gotAudio = true;
    }
    if (msg.type === 'end') {
      console.log(`[WS] Stream complete: ${visemeCount} visemes, audio=${gotAudio}`);
      ws.close();
    }
  } catch (e) {
    console.error('[WS] Parse error:', e.message);
  }
});

ws.on('error', (err) => {
  console.error('[WS] Error:', err.message);
  process.exit(1);
});

ws.on('close', () => {
  console.log('[WS] Closed');
  if (gotViseme) {
    console.log('✓ WS viseme test PASSED');
    process.exit(0);
  } else {
    console.log('✗ WS viseme test FAILED (no visemes received)');
    process.exit(1);
  }
});

setTimeout(() => {
  console.log('✗ WS viseme test TIMEOUT');
  ws.close();
  process.exit(1);
}, 10000);
