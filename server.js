import 'dotenv/config';
import express from 'express';
import fetch from 'node-fetch';
import { WebSocketServer } from 'ws';
import { v4 as uuidv4 } from 'uuid';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { mountFinalizeAndProbes } from './routes/finalize-probe.mjs';
import { metricsRouter, setActiveSessions, recordReconnect } from './routes/metrics.mjs';
import { isOriginAllowed, getAllowedOrigins } from './middleware/origin-allowlist.mjs';
import { validateJWT, maskToken } from './middleware/jwt-validate.mjs';
import {
  phonemeToViseme,
  calculateHoldTime,
  generateTestVisemeStream,
  validateAVSync,
  VISEME_MAP,
  COARTICULATION,
  AV_SYNC
} from './viseme-engine.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const app = express();
app.use(express.json({limit:"1mb"}));

const PORT = Number(process.env.PORT || 8787);
const HOST = '127.0.0.1';
const OLLAMA_HOST  = process.env.OLLAMA_HOST  || 'http://127.0.0.1:11434';
const OLLAMA_MODEL = process.env.OLLAMA_MODEL || 'llama3.1:8b-instruct-q4_K_M';
const LANG         = (process.env.LANG || 'en').toLowerCase();
const ORCH_TOKEN   = (process.env.ORCH_TOKEN || '').trim();
const ORCH_WS_TOKEN= (process.env.ORCH_WS_TOKEN || '').trim();
const ALLOWED_ORIGINS = (process.env.ALLOWED_ORIGINS || '').trim().split(',').map(o => o.trim()).filter(Boolean);

// TTS Configuration
const TTS_SERVICE = process.env.TTS_SERVICE || 'fast'; // 'fast' or 'xtts'
const FAST_TTS_URL = process.env.FAST_TTS_URL || 'http://127.0.0.1:8021';
const XTTS_URL = process.env.XTTS_URL || 'http://127.0.0.1:8020';

// ═══════════════════════════════════════════════════════════════
// STATIC FILES - Serve avatar test interface
// ═══════════════════════════════════════════════════════════════
app.use(express.static(path.join(__dirname, 'public')));

// ═══════════════════════════════════════════════════════════════
// CRITICAL FIX: Health endpoint FIRST - NO AUTH
// ═══════════════════════════════════════════════════════════════
const SERVER_START = Date.now();
app.get('/health', (_req,res)=> res.status(200).json({
  ok: true,
  service: 'orchestrator',
  version: '2.0.0',
  uptime: Math.floor((Date.now() - SERVER_START) / 1000),
  timestamp: new Date().toISOString(),
  lang: LANG,
  model: OLLAMA_MODEL,
  auth: {
    wsAuth: Boolean(ORCH_WS_TOKEN) || Boolean(process.env.JWT_SECRET),
    httpAuth: Boolean(ORCH_TOKEN) || Boolean(process.env.JWT_SECRET),
    jwtEnabled: Boolean(process.env.JWT_SECRET)
  },
  originFiltering: {
    enabled: getAllowedOrigins().length > 0,
    allowedOrigins: getAllowedOrigins().length,
    origins: getAllowedOrigins()
  },
  visemeEngine: {
    visemeGroups: Object.keys(VISEME_MAP).length,
    groups: Object.keys(VISEME_MAP),
    coarticulation: COARTICULATION,
    avSync: AV_SYNC
  }
}));

// ═══════════════════════════════════════════════════════════════
// ANIMATION TEST ENDPOINT - Generate test viseme stream
// ═══════════════════════════════════════════════════════════════
app.get('/test/visemes', (_req, res) => {
  const durationMs = Number(_req.query.duration) || 5000;
  const stream = generateTestVisemeStream(durationMs);
  
  res.json({
    duration: durationMs,
    events: stream.length,
    stream: stream,
    config: {
      visemeMap: VISEME_MAP,
      coarticulation: COARTICULATION,
      avSync: AV_SYNC
    }
  });
});

// ═══════════════════════════════════════════════════════════════
// VALIDATION ENDPOINT - Submit A/V sync metrics for validation
// ═══════════════════════════════════════════════════════════════
app.post('/test/validate-av-sync', (req, res) => {
  const { skewSamples, metadata } = req.body;

  if (!Array.isArray(skewSamples)) {
    return res.status(400).json({ error: 'skewSamples must be an array' });
  }

  const result = validateAVSync(skewSamples);

  res.json({
    ...result,
    metadata: metadata || {},
    timestamp: new Date().toISOString()
  });
});

// ═══════════════════════════════════════════════════════════════
// TRANSCRIBE ENDPOINT - Proxy to local Whisper ASR service
// Available at both /transcribe and /chat/transcribe (for tunnel routing)
// ═══════════════════════════════════════════════════════════════
const WHISPER_ASR_URL = process.env.WHISPER_ASR_URL || 'http://127.0.0.1:18886';

const transcribeHandler = async (req, res) => {
  try {
    const { audio, audioData, language } = req.body;
    const audioInput = audio || audioData;

    console.log('[Transcribe] Request received, audio length:', audioInput?.length || 0);

    if (!audioInput) {
      console.log('[Transcribe] ERROR: No audio data provided');
      return res.status(400).json({
        success: false,
        error: 'No audio data provided'
      });
    }

    // Proxy request to Whisper ASR
    console.log('[Transcribe] Sending to Whisper ASR:', WHISPER_ASR_URL);
    const whisperResponse = await fetch(`${WHISPER_ASR_URL}/transcribe`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        audio: audioInput,
        language: language || 'en'
      })
    });

    if (!whisperResponse.ok) {
      const errorText = await whisperResponse.text();
      console.error('[Transcribe] Whisper error:', errorText);
      return res.status(500).json({
        success: false,
        error: 'Transcription service error'
      });
    }

    const data = await whisperResponse.json();
    const transcribedText = data.text || data.transcription || '';

    console.log('[Transcribe] Success! Transcribed text:', transcribedText.substring(0, 100));

    res.json({
      success: true,
      text: transcribedText
    });
  } catch (error) {
    console.error('[Transcribe] Error:', error.message);
    res.status(500).json({
      success: false,
      error: 'Internal server error'
    });
  }
};

// Register transcribe handler at multiple paths for tunnel compatibility
app.post('/transcribe', transcribeHandler);
app.post('/chat/transcribe', transcribeHandler);

// ═══════════════════════════════════════════════════════════════
// Auth middleware applied AFTER health endpoint and public routes
// ═══════════════════════════════════════════════════════════════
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

// Mount finalize and probe routes
mountFinalizeAndProbes(app);

// Mount metrics endpoint (no auth required, internal use)
app.use('/metrics', metricsRouter);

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

// ═══════════════════════════════════════════════════════════════
// SESSION STORE - For reconnect resume logic
// ═══════════════════════════════════════════════════════════════
const SESSION_TTL = 5 * 60 * 1000; // 5 minutes
const MAX_BUFFERED_EVENTS = 100; // Max events to buffer per session
const sessions = new Map(); // sessionId -> { events: [], lastActivity: timestamp, seq: number }

// Cleanup expired sessions every 2 minutes
setInterval(() => {
  const now = Date.now();
  for (const [sid, session] of sessions.entries()) {
    if (now - session.lastActivity > SESSION_TTL) {
      sessions.delete(sid);
      console.log(`[Session] Expired session ${sid}`);
    }
  }
}, 120_000);

server.on('upgrade', (req, socket, head) => {
  try {
    // Origin validation using allowlist middleware
    if (!isOriginAllowed(req)) {
      const origin = req.headers.origin || 'unknown';
      console.warn(`[WS] Rejected: unauthorized origin ${origin}`);
      socket.destroy();
      return;
    }

    const url = new URL(`http://x${req.url}`);
    const token = url.searchParams.get('token') || req.headers.authorization?.replace('Bearer ', '') || '';

    // JWT validation (if JWT_SECRET is set)
    if (process.env.JWT_SECRET) {
      const jwtResult = validateJWT(token);
      if (!jwtResult.valid) {
        console.warn(`[WS] JWT validation failed: ${jwtResult.error} (token: ${maskToken(token)})`);
        socket.destroy();
        return;
      }
    } else if (process.env.ORCH_WS_TOKEN && token !== process.env.ORCH_WS_TOKEN) {
      // Fallback to ORCH_WS_TOKEN if JWT not enabled
      console.warn(`[WS] Token validation failed (token: ${maskToken(token)})`);
      socket.destroy();
      return;
    }

    wss.handleUpgrade(req, socket, head, (ws) => wss.emit('connection', ws, req));
  } catch (err) {
    console.error(`[WS] Upgrade error: ${err.message}`);
    socket.destroy();
  }
});

// ═══════════════════════════════════════════════════════════════
// WEBSOCKET /ws/speak - Emit {type:"viseme",t,v} with A/V sync
// ═══════════════════════════════════════════════════════════════
wss.on('connection', (ws, req) => {
  const ip = (req.socket.remoteAddress || 'unknown').replace('::ffff:', '');
  const url = new URL(`http://x${req.url}`);

  // Check for reconnect resume parameters
  const resumeSessionId = (url.searchParams.get('resumeSession') || '').trim();
  const lastSeqParam = url.searchParams.get('lastSeq');
  const lastSeq = lastSeqParam ? parseInt(lastSeqParam, 10) : -1;

  let sessionId = resumeSessionId && sessions.has(resumeSessionId) ? resumeSessionId : uuidv4();
  let seq = 0;
  let lastPong = Date.now();
  let isResume = false;

  // Resume existing session or create new one
  if (resumeSessionId && sessions.has(resumeSessionId)) {
    const session = sessions.get(resumeSessionId);
    seq = session.seq;
    isResume = true;
    recordReconnect(); // Track reconnection in metrics
    console.log(`[Session] Resuming session ${sessionId} from seq ${lastSeq}`);

    // Replay missed events (events with seq > lastSeq)
    const missedEvents = session.events.filter(e => e.seq > lastSeq);
    if (missedEvents.length > 0) {
      console.log(`[Session] Replaying ${missedEvents.length} missed events`);
      for (const event of missedEvents) {
        ws.send(JSON.stringify(event));
      }
    }
  } else {
    // New session
    sessions.set(sessionId, {
      events: [],
      lastActivity: Date.now(),
      seq: 0
    });
    console.log(`[Session] Created new session ${sessionId}`);
  }

  // Helper to send event with seq, buffering for resume
  const sendEvent = (event) => {
    const fullEvent = { ...event, seq: seq++, sessionId };
    ws.send(JSON.stringify(fullEvent));

    // Buffer event for potential reconnect
    const session = sessions.get(sessionId);
    if (session) {
      session.events.push(fullEvent);
      session.seq = seq;
      session.lastActivity = Date.now();

      // Trim buffer if too large (keep last MAX_BUFFERED_EVENTS)
      if (session.events.length > MAX_BUFFERED_EVENTS) {
        session.events = session.events.slice(-MAX_BUFFERED_EVENTS);
      }
    }
  };

  // Send connection acknowledgment
  sendEvent({
    type: isResume ? 'resumed' : 'connected',
    t: Date.now(),
    sessionTTL: SESSION_TTL,
    bufferedEvents: MAX_BUFFERED_EVENTS
  });

  // Heartbeat: Send ping every 30s, expect pong within 60s
  const pingInterval = setInterval(() => {
    if (Date.now() - lastPong > 60000) {
      // No pong received for 60s - close connection
      clearInterval(pingInterval);
      ws.terminate();
      return;
    }
    sendEvent({ type: 'ping', t: Date.now() });
  }, 30000);

  // Handle pong from client
  ws.on('pong', () => {
    lastPong = Date.now();
  });

  // Cleanup on close
  ws.on('close', () => {
    clearInterval(pingInterval);
    // Update active session count
    setActiveSessions(wss.clients.size);
  });

  ws.on('message', async (buf) => {
    let msg;
    try {
      msg = JSON.parse(buf.toString());
      console.log('[WS] Received message:', msg.type, msg.text ? `"${msg.text.substring(0, 50)}..."` : '');
    } catch { return; }

    // Handle client pong response
    if (msg?.type === 'pong') {
      lastPong = Date.now();
      return;
    }

    if (msg?.type === 'speak') {
      console.log('[WS] Processing speak request, text length:', msg.text?.length || 0);
      if (!rateAllowed(ip)) {
        console.log('[WS] Rate limited!');

        sendEvent({
          type:'error',
          t: Date.now(),
          code:'rate_limited',
          message:'Too many requests',
          fatal: false
        });
        return;
      }

      const text = String(msg.text || '').slice(0, 1000);
      const startTime = Date.now(); // Monotonic base timestamp

      sendEvent({
        type:'start',
        t: Date.now() - startTime,
        lang: LANG,
        v: 1, // Protocol version
        config: {
          jitterBuffer: AV_SYNC.jitterBuffer,
          skewClamp: AV_SYNC.skewClamp,
          skewTarget: AV_SYNC.skewTarget
        }
      });

      console.log('[WS] User said:', text);
      console.log('[WS] Streaming AI response with sentence-by-sentence TTS...');

      // Stream AI response with real-time TTS
      try {
        const prompt = `You are a helpful AI assistant for PSW (Personal Support Worker) documentation. Keep replies concise and natural for voice conversation.\n\nUser: ${text}\nAssistant:`;

        const ollamaRes = await fetch(`${OLLAMA_HOST}/api/generate`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ model: OLLAMA_MODEL, prompt, stream: true })
        });

        if (!ollamaRes.ok || !ollamaRes.body) {
          throw new Error('Ollama stream failed');
        }

        const reader = ollamaRes.body.getReader();
        const decoder = new TextDecoder();
        let buffer = '';
        let fullResponse = '';

        while (true) {
          const {value, done} = await reader.read();
          if (done) break;

          buffer += decoder.decode(value, {stream: true});
          const lines = buffer.split('\n');
          buffer = lines.pop() || '';

          for (const line of lines) {
            if (!line.trim()) continue;
            try {
              const data = JSON.parse(line);
              if (data.response) {
                fullResponse += data.response;

                // Check for sentence endings
                const sentences = fullResponse.match(/[^.!?]+[.!?]+/g);
                if (sentences && sentences.length > 0) {
                  // Speak completed sentences immediately
                  for (const sentence of sentences) {
                    const trimmed = sentence.trim();
                    if (trimmed.length > 0) {
                      console.log('[WS] Speaking sentence:', trimmed.substring(0, 50) + '...');
                      await streamXTTS(trimmed, LANG, (event) => {
                        if (event.t !== undefined) {
                          event.t = Date.now() - startTime;
                        }
                        sendEvent(event);
                      });
                      // Remove spoken sentence from buffer
                      fullResponse = fullResponse.replace(sentence, '');
                    }
                  }
                }
              }
            } catch (parseErr) {
              console.error('[WS] Parse error:', parseErr.message);
            }
          }
        }

        // Speak any remaining text
        if (fullResponse.trim().length > 0) {
          console.log('[WS] Speaking final fragment:', fullResponse.trim());
          await streamXTTS(fullResponse.trim(), LANG, (event) => {
            if (event.t !== undefined) {
              event.t = Date.now() - startTime;
            }
            sendEvent(event);
          });
        }

        console.log('[WS] Streaming conversation completed');
      } catch (err) {
        console.error('[WS] Streaming error:', err.message);
        // Fallback: speak error message
        try {
          await streamXTTS("I'm sorry, I encountered an error.", LANG, (event) => {
            if (event.t !== undefined) {
              event.t = Date.now() - startTime;
            }
            sendEvent(event);
          });
        } catch {}

        sendEvent({
          type:'done',
          t: Date.now() - startTime,
          duration: 0
        });
      }
    }
  });
});

// ═══════════════════════════════════════════════════════════════
// XTTS NDJSON Adapter with viseme passthrough
// ═══════════════════════════════════════════════════════════════
async function streamXTTS(text, lang, onEvent){
  // Use configured TTS service (Fast TTS or XTTS)
  const ttsUrl = TTS_SERVICE === 'fast' ? FAST_TTS_URL : XTTS_URL;
  const r = await fetch(`${ttsUrl}/speak`, {
    method: "POST",
    headers: {"Content-Type":"application/json"},
    body: JSON.stringify({ text, lang }) // Removed speaker parameter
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
  console.log(`✓ Orchestrator running on http://${HOST}:${PORT}`);
  console.log(`  → Ollama: ${OLLAMA_HOST}`);
  console.log(`  → Language: ${LANG}`);
  console.log(`  → Model: ${OLLAMA_MODEL}`);
  console.log(`  → Auth: ${ORCH_TOKEN ? 'ENABLED' : 'DISABLED'}`);
  console.log(`  → Avatar test UI: http://${HOST}:${PORT}/avatar-test.html`);
  console.log(`  → Viseme engine: ${Object.keys(VISEME_MAP).length} groups configured`);
});
