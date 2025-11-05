#!/bin/bash
# CCRS Orchestrator Fix and Restart Script
# Kills port 8787, fixes auth, and restarts services

set -e

echo "=== CCRS Orchestrator Fix & Restart ==="
echo ""

# Step 1: Kill process on port 8787
echo "Step 1: Killing process on port 8787..."
PID=$(lsof -ti:8787 2>/dev/null || echo "")
if [ -z "$PID" ]; then
    echo "  ✓ Port 8787 is free"
else
    echo "  Found PID(s): $PID"
    kill -9 $PID 2>/dev/null || true
    sleep 2
    # Verify it's dead
    PID2=$(lsof -ti:8787 2>/dev/null || echo "")
    if [ -z "$PID2" ]; then
        echo "  ✓ Successfully killed process on port 8787"
    else
        echo "  ✗ FAILED to kill process, trying again..."
        kill -9 $PID2 2>/dev/null || true
        sleep 2
    fi
fi
echo ""

# Step 2: Backup and fix server.js
echo "Step 2: Fixing server.js auth middleware..."
BACKUP="/Volumes/AI/AI Services/speech-orchestrator-js/server.js.backup.$(date +%s)"
cp "/Volumes/AI/AI Services/speech-orchestrator-js/server.js" "$BACKUP"
echo "  ✓ Backup created: $BACKUP"

cat > "/Volumes/AI/AI Services/speech-orchestrator-js/server.js" << 'ENDOFFILE'
import 'dotenv/config';
import express from 'express';
import fetch from 'node-fetch';
import { WebSocketServer } from 'ws';
import { v4 as uuidv4 } from 'uuid';
import http from 'node:http';
import { mountFinalizeAndProbes } from './routes/finalize-probe.mjs';

const app = express();
app.use(express.json({limit:"1mb"}));

const PORT = Number(process.env.PORT || 8787);
const HOST = '127.0.0.1';
const OLLAMA_HOST  = process.env.OLLAMA_HOST  || 'http://127.0.0.1:11434';
const OLLAMA_MODEL = process.env.OLLAMA_MODEL || 'llama3.1:8b-instruct-q4_K_M';
const LANG         = (process.env.LANG || 'en').toLowerCase();
const ORCH_TOKEN   = (process.env.ORCH_TOKEN || '').trim();
const ORCH_WS_TOKEN= (process.env.ORCH_WS_TOKEN || '').trim();

// Health endpoint FIRST - no auth required
app.get('/health', (_req,res)=> res.status(200).json({
  ok:true, lang: LANG, model: OLLAMA_MODEL,
  wsAuth: Boolean(ORCH_WS_TOKEN), httpAuth: Boolean(ORCH_TOKEN)
}));

// HTTP auth middleware for protected routes (applied AFTER health)
app.use((req,res,next)=>{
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

// Mount finalize and probe routes (these will have auth)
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

// XTTS NDJSON Adapter
async function streamXTTS(text, lang, onEvent){
  const r = await fetch("http://127.0.0.1:8020/speak", {
    method: "POST",
    headers: {"Content-Type":"application/json"},
    body: JSON.stringify({ text, lang, speaker:"female" })
  });
  if (!r.ok || !r.body) throw new Error("XTTS bad response");
  const reader = r.body.getReader();
  const decoder = new TextDecoder();
  let buf = "";
  for(;;){
    const {value, done} = await reader.read();
    if (done) break;
    buf += decoder.decode(value, {stream:true});
    let nl;
    while ((nl = buf.indexOf("\n")) >= 0){
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl+1);
      if (!line) continue;
      try {
        const o = JSON.parse(line);
        if (o.kind === "viseme") onEvent({type:"viseme", t:o.t, v:o.v});
        else if (o.kind === "audio") onEvent({type:"audio", mime:o.mime||"audio/wav", chunk:o.chunk});
        else if (o.kind === "end") { onEvent({type:"done"}); return; }
      } catch {}
    }
  }
}

server.listen(PORT, HOST, () => {
  console.log(`Orchestrator (JS) on http://${HOST}:${PORT} -> ${OLLAMA_HOST} LANG=${LANG} MODEL=${OLLAMA_MODEL}`);
});
ENDOFFILE

echo "  ✓ Fixed server.js - health endpoint now bypasses auth"
echo ""

# Step 3: Ensure reports directory exists
echo "Step 3: Verifying reports directory..."
mkdir -p "/Volumes/PROJECTS/CCRS/PSW-REPORTS"
echo "  ✓ Reports directory ready"
echo ""

# Step 4: Start orchestrator
echo "Step 4: Starting orchestrator..."
cd "/Volumes/AI/AI Services/speech-orchestrator-js"
node server.js > /tmp/ccrs-orchestrator.log 2>&1 &
ORCH_PID=$!
echo "  ✓ Orchestrator started (PID: $ORCH_PID)"
echo "  Log: /tmp/ccrs-orchestrator.log"
sleep 3
echo ""

# Step 5: Test health endpoint
echo "Step 5: Testing health endpoint (NO AUTH)..."
HEALTH=$(curl -s http://127.0.0.1:8787/health || echo '{"error":"failed"}')
echo "  Response: $HEALTH"
if echo "$HEALTH" | grep -q '"ok":true'; then
    echo "  ✓ Health endpoint working!"
else
    echo "  ✗ Health endpoint failed!"
    echo "  Check log: tail -f /tmp/ccrs-orchestrator.log"
    exit 1
fi
echo ""

echo "=== ORCHESTRATOR READY ==="
echo ""
echo "Next steps:"
echo "1. Test French probe: curl -X POST http://127.0.0.1:8787/convo/probe -H 'Content-Type: application/json' -H 'Authorization: Bearer 179e5120498d3fff1d744b8f4a3ab817' -d '{\"lang\":\"fr\"}'"
echo "2. Monitor logs: tail -f /tmp/ccrs-orchestrator.log"
echo "3. Check other services with MASTER.sh"
echo ""
