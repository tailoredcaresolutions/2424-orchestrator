#!/bin/bash
set -euo pipefail

TIMESTAMP=$(date +%s)
STATUS_JSON="/tmp/ccrs-status-${TIMESTAMP}.json"
REPORTS_ROOT="/Volumes/AINAS/PROJECTS/PSW-REPORTS"
SERVICES_ROOT="/Volumes/AI/AI Services"
MODELS_ROOT="/Volumes/AI/Models"
ORCH_DIR="${SERVICES_ROOT}/speech-orchestrator-js"
ENVF="${ORCH_DIR}/.env"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log() { echo -e "${GREEN}[✓]${NC} $*"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $*"; }
err() { echo -e "${RED}[✗]${NC} $*"; }
info() { echo -e "${BLUE}[i]${NC} $*"; }
mask() { local t="$1"; [ ${#t} -gt 8 ] && echo "${t:0:4}****${t: -4}" || echo "****"; }

STATUS='{}'
add_status() { STATUS=$(echo "$STATUS" | jq --arg k "$1" --arg v "$2" '. + {($k): $v}'); }

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "   CCRS ULTIMATE SETUP & VERIFICATION"
echo "═══════════════════════════════════════════════════════════════"
echo ""

# ═══ PHASE 1: BASE DIRECTORIES ═══
info "Phase 1: Verifying base directories..."
mkdir -p "$SERVICES_ROOT" "$MODELS_ROOT" "$REPORTS_ROOT"
mkdir -p "${SERVICES_ROOT}/reporting/templates" "${SERVICES_ROOT}/reporting/bin"
mkdir -p "${MODELS_ROOT}/piper" "${MODELS_ROOT}/nmt/nllb200"
log "Base directories verified"
add_status "dirs" "ok"

# ═══ PHASE 2: VERIFY/START SERVICES ═══
info "Phase 2: Verifying services..."

# Translator (18900)
if lsof -i :18900 >/dev/null 2>&1; then
    log "Translator running on 18900"
    add_status "translator" "running"
else
    warn "Translator not running (will show [translation_pending])"
    add_status "translator" "offline"
fi

# Whisper ASR (18886)
if lsof -i :18886 >/dev/null 2>&1; then
    log "Whisper ASR running on 18886"
    add_status "whisper" "running"
else
    warn "Whisper ASR not running (optional)"
    add_status "whisper" "offline"
fi

# XTTS (8020)
if lsof -i :8020 >/dev/null 2>&1; then
    log "XTTS running on 8020"
    add_status "xtts" "running"
else
    warn "XTTS not running (optional for smoke test)"
    add_status "xtts" "offline"
fi

# Ollama (18888 for gateway)
if lsof -i :18888 >/dev/null 2>&1; then
    log "Ollama gateway running on 18888"
    add_status "ollama" "running"
else
    warn "Ollama not running (chat unavailable)"
    add_status "ollama" "offline"
fi

# ═══ PHASE 3: ORCHESTRATOR REPAIR ═══
info "Phase 3: Repairing orchestrator..."

cd "$ORCH_DIR"

# Verify package.json has type:module
if grep -q '"type".*:.*"module"' package.json; then
    log "ESM module type verified"
    add_status "esm" "ok"
else
    err "package.json missing type:module"
    add_status "esm" "fail"
    exit 1
fi

# Check server.js structure
EXPRESS_JSON_COUNT=$(grep -c 'app\.use(express\.json' server.js || echo "0")
if [ "$EXPRESS_JSON_COUNT" -eq 1 ]; then
    log "Single express.json middleware found"
    add_status "express_json" "ok"
else
    warn "Multiple express.json found (count: ${EXPRESS_JSON_COUNT})"
    add_status "express_json" "multiple"
fi

# Stop existing server
if lsof -i :8787 >/dev/null 2>&1; then
    info "Stopping existing orchestrator..."
    lsof -ti :8787 | xargs kill -9 2>/dev/null || true
    sleep 2
fi

# Start orchestrator
info "Starting orchestrator..."
node server.js >/tmp/orchestrator-${TIMESTAMP}.log 2>&1 &
ORCH_PID=$!
sleep 4

if lsof -i :8787 >/dev/null 2>&1; then
    log "Orchestrator running (PID: ${ORCH_PID})"
    add_status "orchestrator" "running"
    add_status "orch_pid" "$ORCH_PID"
else
    err "Orchestrator failed to start"
    add_status "orchestrator" "failed"
    cat "/tmp/orchestrator-${TIMESTAMP}.log"
    exit 1
fi

# Test /health
HEALTH=$(curl -sf http://127.0.0.1:8787/health 2>/dev/null || echo '{}')
if echo "$HEALTH" | jq -e '.ok' >/dev/null 2>&1; then
    log "/health endpoint OK"
    add_status "health" "ok"
else
    warn "/health endpoint failed"
    add_status "health" "fail"
fi

# ═══ PHASE 4: TEMPLATES & PDF ═══
info "Phase 4: Verifying templates..."

TPL_DIR="${SERVICES_ROOT}/reporting/templates"
BIN_DIR="${SERVICES_ROOT}/reporting/bin"

for tpl in report.md report.html; do
    if [ -f "${TPL_DIR}/${tpl}" ]; then
        log "Template exists: ${tpl}"
    else
        warn "Template missing: ${tpl}"
    fi
done

if [ -f "${BIN_DIR}/render_pdf.js" ]; then
    if grep -q "printBackground.*true" "${BIN_DIR}/render_pdf.js"; then
        log "PDF renderer configured correctly"
        add_status "pdf" "ok"
    else
        warn "PDF renderer may need printBackground:true"
        add_status "pdf" "check"
    fi
else
    warn "PDF renderer missing"
    add_status "pdf" "missing"
fi

# ═══ PHASE 5: ANIMATION VERIFICATION ═══
info "Phase 5: Verifying animation..."

SVG_PATH="${ORCH_DIR}/public/avatar.svg"
REQUIRED_VISEMES=("viseme-MBP" "viseme-AI" "viseme-E" "viseme-O" "viseme-U" "viseme-FV" "viseme-L" "viseme-rest")

if [ -f "$SVG_PATH" ]; then
    MISSING=0
    for v in "${REQUIRED_VISEMES[@]}"; do
        grep -q "id=\"${v}\"" "$SVG_PATH" || ((MISSING++))
    done
    if [ $MISSING -eq 0 ]; then
        log "All 8 viseme groups verified"
        add_status "visemes" "ok"
    else
        warn "${MISSING} viseme groups missing"
        add_status "visemes" "partial"
    fi
else
    warn "Avatar SVG not found"
    add_status "visemes" "missing"
fi

# ═══ PHASE 6: SMOKE TEST WITH FRENCH → ENGLISH ═══
info "Phase 6: Running smoke test (French → English)..."

ORCH_TOKEN=$(grep "^ORCH_TOKEN=" "$ENVF" 2>/dev/null | cut -d= -f2 | tr -d '"' || echo "")
SESSION_ID="smoke-${TIMESTAMP}"

PAYLOAD=$(jq -n \
  --arg sid "$SESSION_ID" \
  --arg notes "Le patient était très calme et coopératif aujourd'hui" \
  '{
    sessionId: $sid,
    lang: "fr",
    client: { id: "C001", name: "Jean Dupont" },
    psw: { id: "P042", name: "Marie Laurent" },
    time: { started: "2024-11-04T09:00:00", finished: "2024-11-04T10:30:00" },
    dar: {
      data: "Le client était assis dans le salon",
      action: "Aide fournie pour les soins personnels",
      response: "Le client a coopéré et a exprimé sa gratitude"
    },
    adls: {
      personalCare: "Assistance complète",
      mobility: "Marcheur avec assistance",
      nutrition: { meal: "Déjeuner", intake: "75%", items: ["soupe", "sandwich", "fruit"] },
      continence: "Continent",
      mood: "Joyeux",
      social: "Engagé en conversation",
      safety: "Aucun problème"
    },
    observations: {
      vitals: { bp: "120/80", hr: "72", temp: "36.8", spo2: "98%" },
      medications: [{ name: "Aspirine", dose: "81mg", time: "09:30", source: "Dispensé" }],
      pain: { scale: "2", location: "genou" }
    },
    followup: { notifyRN: false, reason: "", nextVisit: "2024-11-05" },
    notes: $notes
  }')

info "Sending finalization request with French content..."

RESP=$(curl -sf -w "\nHTTP_CODE:%{http_code}\n" \
  -X POST http://127.0.0.1:8787/report/finalize \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${ORCH_TOKEN}" \
  --data-binary "$PAYLOAD" 2>&1 || echo '{"error":"request_failed"}
HTTP_CODE:000')

HTTP_CODE=$(echo "$RESP" | grep "HTTP_CODE:" | cut -d: -f2)
BODY=$(echo "$RESP" | grep -v "HTTP_CODE:")

if [ "$HTTP_CODE" = "200" ]; then
    log "Finalization returned HTTP 200"
    add_status "finalize_http" "200"
    
    SUCCESS=$(echo "$BODY" | jq -r '.success // false' 2>/dev/null)
    JSON_PATH=$(echo "$BODY" | jq -r '.artifacts.json // ""' 2>/dev/null)
    
    if [ "$SUCCESS" = "true" ] && [ -n "$JSON_PATH" ] && [ -f "$JSON_PATH" ]; then
        log "Artifacts created at: $(dirname "$JSON_PATH")"
        add_status "artifacts_created" "true"
        add_status "artifacts_path" "$(dirname "$JSON_PATH")"
        
        # Verify English-only output
        info "Verifying English-only output..."
        FRENCH_CHECK=$(grep -iE "était|très|calme|coopératif|aujourd'hui|assis|salon|fournie|soins|gratitude|complète|marcheur|déjeuner|soupe|aucun|problème|joyeux|genou|dispensé" "$JSON_PATH" 2>/dev/null || echo "")
        
        if [ -z "$FRENCH_CHECK" ]; then
            log "✓ PASS: No French text detected in report.json"
            add_status "english_only" "pass"
        else
            warn "⚠ French text still present (translator may be offline)"
            add_status "english_only" "french_detected"
        fi
        
        # Check for translation_pending markers
        PENDING_CHECK=$(grep -c "\[translation_pending\]" "$JSON_PATH" 2>/dev/null || echo "0")
        if [ "$PENDING_CHECK" -gt 0 ]; then
            warn "Found ${PENDING_CHECK} [translation_pending] markers"
            add_status "translation_pending_count" "$PENDING_CHECK"
        else
            log "No [translation_pending] markers"
            add_status "translation_pending_count" "0"
        fi
        
        # Verify all artifact files
        ARTIFACT_DIR=$(dirname "$JSON_PATH")
        for ext in json md html pdf; do
            if [ -f "${ARTIFACT_DIR}/report.${ext}" ]; then
                log "✓ report.${ext} exists"
            else
                warn "✗ report.${ext} missing"
            fi
        done
    else
        err "Finalization succeeded but artifacts not found"
        add_status "artifacts_created" "false"
    fi
else
    err "Finalization failed with HTTP ${HTTP_CODE}"
    add_status "finalize_http" "$HTTP_CODE"
fi

# ═══ PHASE 7: WRITE STATUS JSON ═══
STATUS=$(echo "$STATUS" | jq --arg ts "$TIMESTAMP" '. + {
    timestamp: $ts,
    completed_at: (now | todate),
    masked_token: "'$(mask "$ORCH_TOKEN")'"
}')

echo "$STATUS" | jq . > "$STATUS_JSON"
log "Status written to ${STATUS_JSON}"

# ═══ FINAL SUMMARY ═══
echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "   CCRS ULTIMATE SETUP COMPLETE"
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "SERVICE STATUS:"
printf "%-20s %-10s\n" "Service" "Status"
echo "─────────────────────────────────────────────────────────────"
printf "%-20s %-10s\n" "Orchestrator (8787)" "$(lsof -i :8787 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "Translator (18900)" "$(lsof -i :18900 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "Whisper ASR (18886)" "$(lsof -i :18886 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "XTTS (8020)" "$(lsof -i :8020 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "Ollama (18888)" "$(lsof -i :18888 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
echo ""
echo "CONFIGURATION:"
echo "  Reports: ${REPORTS_ROOT}"
echo "  Auth Token: $(mask "$ORCH_TOKEN")"
echo "  Status JSON: ${STATUS_JSON}"
echo ""
echo "Next steps:"
echo "  • Run: bash ccrs-report.sh (for detailed status)"
echo "  • View: cat ${STATUS_JSON} | jq ."
echo ""
