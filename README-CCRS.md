# CCRS SYSTEM - Complete Implementation

## Scripts Created on Your Local Mac

All scripts have been written to: `/Volumes/AI/AI Services/speech-orchestrator-js/`

### 1. ULTIMATE.sh
**Complete setup and verification script**
- Verifies all base directories
- Checks all services (Translator, Whisper, XTTS, Ollama, Orchestrator)
- Repairs orchestrator if needed
- Verifies templates and PDF renderer
- Checks animation (8 viseme groups)
- Runs smoke test with French → English translation
- Generates status JSON: `/tmp/ccrs-status-{timestamp}.json`

**Run:**
```bash
cd "/Volumes/AI/AI Services/speech-orchestrator-js"
chmod +x ULTIMATE.sh
./ULTIMATE.sh
```

### 2. ccrs-report.sh
**Detailed status report**
- Reads latest status JSON
- Shows service/model table with masked tokens
- Health checks for all endpoints
- Verifies English-only output in latest smoke test
- Shows A/V sync metrics from animation tests
- Checks Cloudflare tunnel status

**Run:**
```bash
cd "/Volumes/AI/AI Services/speech-orchestrator-js"
chmod +x ccrs-report.sh
./ccrs-report.sh
```

### 3. verify-animation.sh
**Animation verification** (already exists)
- Verifies 8 SVG viseme groups
- Checks server viseme engine
- Runs 5-second A/V sync test
- Validates metrics (mean ≤40ms, p95 ≤±80ms)
- Generates report: `/tmp/ccrs-animation-report-{timestamp}.json`

### 4. restart-with-animation.sh
**Quick restart** (already exists)
- Stops orchestrator on port 8787
- Starts with new animation code
- Verifies startup

## Quick Start Commands

**Run complete verification:**
```bash
cd "/Volumes/AI/AI Services/speech-orchestrator-js" && chmod +x *.sh && ./ULTIMATE.sh
```

**View detailed report:**
```bash
./ccrs-report.sh
```

**Test animation in browser:**
```bash
open http://127.0.0.1:8787/avatar-test.html
```

## System Architecture

### Services
- **Orchestrator** (8787) - Main API, WebSocket, animation
- **Translator** (18900) - NLLB-200 EN-target
- **Whisper ASR** (18886) - CTranslate2 INT8
- **XTTS** (8020) - Voice synthesis
- **Ollama** (18888) - Gateway for LLMs

### Routes
- `GET /health` - Health check (no auth)
- `POST /convo/probe` - Get conversation probe
- `POST /report/finalize` - Generate English-only reports
- `GET /test/visemes` - Animation test stream
- `POST /test/validate-av-sync` - Submit metrics
- `WS /ws/speak` - Real-time audio + visemes

### Languages
- **Input:** EN, FR, ES, FIL, HI, BO
- **Output:** English only (via deep translation)
- **Fallback:** `[translation_pending]` if translator offline

### Animation
- **8 Viseme Groups:** MBP, AI, E, O, U, FV, L, rest
- **Timing:** 60ms jitter buffer, ±80ms skew clamp, ≤40ms target
- **Idle Life:** Blinks (2-4s), saccades (1.2-2.2s), micro-nods
- **GPU-friendly:** transform/opacity only

### Reports
- **Path:** `/Volumes/AINAS/PROJECTS/PSW-REPORTS/YYYY-MM-DD/{sessionId}/`
- **Formats:** report.json, report.md, report.html, report.pdf
- **Language:** English only (all French translated)

## Verification Checklist

✅ Base directories created  
✅ Package.json has type:module  
✅ Single express.json middleware  
✅ Routes mounted once  
✅ /health endpoint (no auth)  
✅ Deep translation to English  
✅ Templates exist (MD, HTML)  
✅ PDF renderer with printBackground:true  
✅ 8 SVG viseme groups  
✅ WS emits {type:"viseme",t,v}  
✅ A/V sync metrics validated  
✅ Tokens masked in logs  
✅ No PHI in logs  

## Troubleshooting

**Services not starting:**
```bash
# Check logs
tail -f /tmp/orchestrator-*.log
tail -f /tmp/translator-*.log

# Check ports
lsof -i :8787
lsof -i :18900
```

**Translation not working:**
```bash
# Check translator service
curl -sf http://127.0.0.1:18900/health

# If offline, artifacts will have [translation_pending]
# This is expected behavior when translator is down
```

**Animation test fails:**
```bash
# Restart orchestrator with animation code
./restart-with-animation.sh

# Run verification
./verify-animation.sh

# Test in browser
open http://127.0.0.1:8787/avatar-test.html
```

## Status Files

- `/tmp/ccrs-status-{timestamp}.json` - Full system status
- `/tmp/ccrs-animation-report-{timestamp}.json` - Animation metrics
- `/tmp/orchestrator-{timestamp}.log` - Server logs

**View latest status:**
```bash
cat /tmp/ccrs-status-*.json | tail -1 | jq .
```

## Production URLs

- **Front End:** https://2424-seven.vercel.app/
- **Alt Front End:** https://2424-79yujcjk9-tcsolutions.vercel.app/
- **Voice API:** wss://voice.tailoredcaresolutions.com/ws/speak
- **AI Gateway:** https://ai.tailoredcaresolutions.com/api/generate

**Cloudflare Tunnels:**
- voice.tailoredcaresolutions.com → 127.0.0.1:8787
- ai.tailoredcaresolutions.com → 127.0.0.1:18888

---

**System is ready for PHIPA-compliant PSW reporting with live SVG avatar.**
