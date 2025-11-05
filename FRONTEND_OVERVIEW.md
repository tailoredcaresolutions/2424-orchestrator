# CCRS Front-End Overview

## Where It Lives

The CCRS front-end is deployed on Vercel and maintained from a separate IDE. **Do not modify or redeploy from this environment.**

**Production URLs:**
- Primary: https://2424-seven.vercel.app/
- Alternate: https://2424-79yujcjk9-tcsolutions.vercel.app/

These deployments are **read-only** from this codebase.

---

## How It Works

### Connection Architecture

The front-end connects to the backend via **Cloudflare tunnels**:

| Tunnel Host | Route | Backend |
|------------|-------|---------|
| `voice.tailoredcaresolutions.com` | `/chat`, `/ws/speak` | 127.0.0.1:8787 (Orchestrator) |
| `ai.tailoredcaresolutions.com` | `/api/generate` | 127.0.0.1:18888 (Gateway) |

### WebSocket Configuration

**Environment Variables (Next.js):**
```bash
NEXT_PUBLIC_SPEECH_WS_URL=wss://voice.tailoredcaresolutions.com/ws/speak
NEXT_PUBLIC_SPEECH_WS_TOKEN=<optional-token>
```

The front-end opens a WebSocket connection to `/ws/speak` with optional query parameter `?token=<WS_TOKEN>`.

### NDJSON Event Protocol

Events are sent as **newline-delimited JSON** over the WebSocket:

| Event Type | Payload | Purpose |
|-----------|---------|---------|
| `start` | `{type:"start", id, lang, config}` | Session begins |
| `viseme` | `{type:"viseme", t:<ms>, v:<viseme>, hold:<ms>}` | Mouth shape timing |
| `audio` | `{type:"audio", mime:"audio/wav", chunk:<base64>}` | Audio chunk |
| `emotion` | `{type:"emotion", ...}` | Emotional state |
| `done` | `{type:"done", id, duration}` | Session ends |

---

## SVG Avatar Animation

### Viseme Groups (CSS Class IDs)

The avatar SVG contains mouth shape elements with these IDs:

| Viseme Group | Phonemes | CSS Class |
|--------------|----------|-----------|
| **MBP** | M, B, P | `.viseme-MBP` |
| **AI** | AH, AY, EY | `.viseme-AI` |
| **E** | EH, AE | `.viseme-E` |
| **O** | OH, AO, OW | `.viseme-O` |
| **U** | UW, UH | `.viseme-U` |
| **FV** | F, V | `.viseme-FV` |
| **L** | L | `.viseme-L` |
| **rest** | Silence | `.viseme-rest` |

### Client-Side Timing Rules

**A/V Synchronization:**
- **Jitter Buffer:** ≈60ms (absorbs network variance)
- **Skew Clamp:** ±80ms (max audio-visual offset)
- **Skew Target:** ≤40ms (ideal sync)
- **Crossfade:** 40ms (smooth viseme transitions)

**Idle Life Animations:**
- **Blink:** Every 2–4 seconds
- **Saccades (eye darts):** Every 1.2–2.2 seconds
- **Micro-nods:** Subtle head movement

---

## Browser Audio Policy

**User Gesture Requirement:**
Audio playback will **fail silently** unless initiated by a user interaction (tap, click, keypress).

**Implementation:**
- Front-end disables audio until first user gesture
- Shows "Tap to start" prompt
- Queues audio chunks and plays after gesture

---

## Production Verification Checklist

### 1. Verify Front-End Deployment
- [ ] https://2424-seven.vercel.app/ loads
- [ ] Console shows no CORS errors
- [ ] WS connection to `wss://voice.tailoredcaresolutions.com/ws/speak` succeeds

### 2. Check Environment Variables
```bash
# In Vercel dashboard or .env.local
NEXT_PUBLIC_SPEECH_WS_URL=wss://voice.tailoredcaresolutions.com/ws/speak
NEXT_PUBLIC_SPEECH_WS_TOKEN=<if-configured>
```

### 3. Test WebSocket Connection
```javascript
// Browser DevTools Console
const ws = new WebSocket('wss://voice.tailoredcaresolutions.com/ws/speak?token=<TOKEN>');
ws.onmessage = e => console.log(JSON.parse(e.data));
ws.onopen = () => ws.send(JSON.stringify({type:'speak', text:'test', language:'en'}));
```

### 4. Verify Backend Services
```bash
# Run on server
curl http://127.0.0.1:8787/health
curl http://127.0.0.1:18888/health
```

### 5. Check Cloudflare Tunnels
- [ ] `voice.tailoredcaresolutions.com` routes to Orchestrator (8787)
- [ ] `ai.tailoredcaresolutions.com` routes to Gateway (18888)
- [ ] SSL certificates valid

---

## Troubleshooting

### WebSocket 101 Errors (Switching Protocols)

**Symptom:** Connection fails with 101 error

**Checks:**
1. Verify WS URL starts with `wss://` (not `https://`)
2. Check token query parameter if authentication enabled
3. Confirm Cloudflare tunnel is running
4. Test direct connection: `ws://127.0.0.1:8787/ws/speak` (local only)

### No Audio Playback

**Symptom:** Visemes animate but no sound

**Checks:**
1. Ensure user clicked/tapped before audio starts
2. Check browser console for autoplay policy errors
3. Verify audio chunks arriving: `ws.onmessage` shows `type:"audio"`
4. Test with headphones (some devices block speaker output)

### Viseme Sync Drift

**Symptom:** Mouth movements lag audio

**Adjustments:**
- Increase jitter buffer (network latency)
- Reduce skew target (tighter sync)
- Check client clock drift (NTP sync)

---

## Alignment: Front-End ↔ Back-End

| Component | Service | Port | Tunnel Route |
|-----------|---------|------|--------------|
| **Chat & WS** | Orchestrator | 8787 | `voice.tailoredcaresolutions.com/chat`, `/ws/speak` |
| **LLM Gateway** | AI Gateway | 18888 | `ai.tailoredcaresolutions.com/api/generate` |
| **Translation** | NMT Service | 18900 | (Internal only) |
| **TTS** | XTTS | 8020 | (Internal only) |
| **ASR** | Whisper | 18886 | (Internal only) |

**Do NOT modify:**
- Cloudflare tunnel configuration
- Front-end Vercel deployment
- Service ports (locked in)

**Safe to change:**
- Backend service code (within existing ports)
- Internal routing between services
- Model/voice configurations
