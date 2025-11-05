import 'dotenv/config';
import express from 'express';
import fetch from 'node-fetch';
import { WebSocketServer } from 'ws';
import { v4 as uuidv4 } from 'uuid';
import http from 'node:http';
import { mountFinalizeAndProbes } from './routes/finalize-probe.mjs';

const app = express();
app.use(express.json({ limit: '1mb' }));

const PORT = Number(process.env.PORT || 8787);
const HOST = '127.0.0.1';
const OLLAMA_HOST  = process.env.OLLAMA_HOST  || 'http://127.0.0.1:11434';
const OLLAMA_MODEL = process.env.OLLAMA_MODEL || 'llama3.1:8b-instruct-q4_K_M';
const LANG         = (process.env.LANG || 'en').toLowerCase();
const ORCH_TOKEN   = (process.env.ORCH_TOKEN || '').trim();
const ORCH_WS_TOKEN= (process.env.ORCH_WS_TOKEN || '').trim();

// health endpoint (no auth required)
app.get('/health', (_req,res)=> res.status(200).json({
  status: 'healthy',
  ok:true, 
  lang: LANG, 
  model: OLLAMA_MODEL,
  wsAuth: Boolean(ORCH_WS_TOKEN), 
  httpAuth: Boolean(ORCH_TOKEN),
  timestamp: new Date().toISOString()
}));

// HTTP auth for protected routes (not health)
app.use((req,res,next)=>{
  // Skip auth for health endpoint
  if (req.path === '/health') return next();
  
  if (!ORCH_TOKEN) return next();
  const hdr = (req.headers['authorization']||'').toString();
  if (!hdr.startsWith(`Bearer ${ORCH_TOKEN}`)) return res.status(401).json({error:'unauthorized'});
  next();
});

app.post('/chat', async (req, res) => {
  try {
    const text = (req.body?.text || '').toString().slice(0, 6000);
    const prompt = `Keep replies concise for voice.\nUser: ${text}\nAssistant:`;
    const r = await fetch(`${OLLAMA_HOST}/api/generate`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ model: OLLAMA_MODEL, prompt })
    });
    const out = await r.json().catch(() => ({}));
    res.json({ text: out?.response || 'Hello there.' });
  } catch (e) {
    res.status(500).json({ error: 'chat_failed', detail: (e && e.message) || 'unknown' });
  }
});

// Mount finalize and probe routes
mountFinalizeAndProbes(app);

const server = http.createServer(app);
const wss = new WebSocketServer({ noServer: true });

// rate limit
const rate = { windowMs: 10_000, max: 5 };
const buckets = new Map();
const rateAllowed = (ip)=> {
  const now = Date.now();
  const arr = (buckets.get(ip) || []).filter(t => now - t <= rate.windowMs);
  if (arr.length >= rate.max) return false;
  arr.push(now); buckets.set(ip, arr); return true;
};

server.on('upgrade', (req, socket, head) => {
  try {
    const url = new URL(`http://x${req.url}`);
    const token = (url.searchParams.get('token') || '').trim();
    if ((process.env.ORCH_WS_TOKEN||'').trim() && token !== (process.env.ORCH_WS_TOKEN||'').trim()) {
      socket.destroy(); return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
  } catch { socket.destroy(); }
});

wss.on('connection', (ws, req) => {
  const ip = (req.socket.remoteAddress || 'unknown').replace('::ffff:', '');
  ws.on('message', async (buf) => {
    let msg; try { msg = JSON.parse(buf.toString()); } catch { return; }
    if (msg?.type === 'speak') {
      if (!rateAllowed(ip)) { ws.send(JSON.stringify({ type:'error', code:'rate_limited', message:'Too many requests' })); return; }
      const id = uuidv4();
      ws.send(JSON.stringify({ type:'start', id, lang: LANG }));
      const seq = ['MBP','AI','E','O','U','FV','L','rest'];
      let t = 0;
      for (let i = 0; i < Math.max(6, String(msg.text||'').length/4); i++) {
        ws.send(JSON.stringify({ type:'viseme', t, v: seq[i % seq.length] }));
        await new Promise(r => setTimeout(r, 80));
        t += 0.14;
      }
      ws.send(JSON.stringify({ type:'done', id }));
    }
  });
});

server.listen(PORT, HOST, () => {
  console.log(`Orchestrator (JS) on http://${HOST}:${PORT} -> ${OLLAMA_HOST} LANG=${LANG} MODEL=${OLLAMA_MODEL}`);
  console.log(`Health check: http://${HOST}:${PORT}/health (no auth required)`);
  console.log(`Other endpoints require: Bearer ${ORCH_TOKEN.substring(0,8)}...`);
});
