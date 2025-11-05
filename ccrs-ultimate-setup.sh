#!/bin/bash
set -euo pipefail

# CCRS ULTIMATE Setup & Verification Script
# Verifies first, fixes only what's missing, runs strict finalization smoke test

TIMESTAMP=$(date +%s)
STATUS_JSON="/tmp/ccrs-status-${TIMESTAMP}.json"
REPORTS_ROOT="/Volumes/AINAS/PROJECTS/PSW-REPORTS"
SERVICES_ROOT="/Volumes/AI/AI Services"
MODELS_ROOT="/Volumes/AI/Models"
ORCH_DIR="${SERVICES_ROOT}/speech-orchestrator-js"
ENVF="${ORCH_DIR}/.env"

# Colors
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

log() { echo -e "${GREEN}[✓]${NC} $*"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $*"; }
err() { echo -e "${RED}[✗]${NC} $*"; }
info() { echo -e "${BLUE}[i]${NC} $*"; }

mask_token() { local t="$1"; [ ${#t} -gt 8 ] && echo "${t:0:4}****${t: -4}" || echo "****"; }

# Initialize status tracking
STATUS_DATA='{}'
add_status() { STATUS_DATA=$(echo "$STATUS_DATA" | jq --arg k "$1" --arg v "$2" '. + {($k): $v}'); }

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "   CCRS ULTIMATE Setup & Verification"
echo "═══════════════════════════════════════════════════════════════"
echo ""

# ============================================================
# PHASE 1: VERIFY BASE DIRECTORIES
# ============================================================
info "Phase 1: Verifying base directories..."
mkdir -p "$SERVICES_ROOT" "$MODELS_ROOT" "$REPORTS_ROOT"
mkdir -p "${SERVICES_ROOT}/reporting/templates" "${SERVICES_ROOT}/reporting/bin"
mkdir -p "${MODELS_ROOT}/piper" "${MODELS_ROOT}/nmt/nllb200"
log "Base directories verified"
add_status "dirs_verified" "true"

# Fix REPORTS_DIR in .env
if grep -q "^REPORTS_DIR=" "$ENVF" 2>/dev/null; then
    if grep -q "REPORTS_DIR=\"${REPORTS_ROOT}\"" "$ENVF"; then
        log "REPORTS_DIR already correct in .env"
    else
        info "Updating REPORTS_DIR in .env..."
        sed -i.bak "s|^REPORTS_DIR=.*|REPORTS_DIR=\"${REPORTS_ROOT}\"|" "$ENVF"
        log "REPORTS_DIR updated to ${REPORTS_ROOT}"
    fi
else
    echo "REPORTS_DIR=\"${REPORTS_ROOT}\"" >> "$ENVF"
    log "REPORTS_DIR added to .env"
fi
add_status "reports_dir" "$REPORTS_ROOT"

# Read tokens
ORCH_TOKEN=$(grep "^ORCH_TOKEN=" "$ENVF" 2>/dev/null | cut -d= -f2 | tr -d '"' | head -1 || echo "")
ORCH_WS_TOKEN=$(grep "^ORCH_WS_TOKEN=" "$ENVF" 2>/dev/null | cut -d= -f2 | tr -d '"' | head -1 || echo "")
[ -n "$ORCH_TOKEN" ] && log "Auth token loaded: $(mask_token "$ORCH_TOKEN")"

# ============================================================
# PHASE 2: VERIFY SERVICES (skip if running)
# ============================================================
info "Phase 2: Verifying services..."

# Check Orchestrator (8787)
if lsof -i :8787 >/dev/null 2>&1; then
    log "Orchestrator already running on port 8787"
    add_status "orchestrator_port" "running"
else
    warn "Orchestrator not running (will start in Phase 4)"
    add_status "orchestrator_port" "stopped"
fi

# Check Translator (18900)
if lsof -i :18900 >/dev/null 2>&1; then
    log "Translator already running on port 18900"
    add_status "translator_port" "running"
else
    warn "Translator not running on port 18900"
    TRANS_DIR="${SERVICES_ROOT}/nmt-translator"
    if [ -d "$TRANS_DIR" ] && [ -f "${TRANS_DIR}/server.py" ]; then
        info "Starting translator service..."
        cd "$TRANS_DIR"
        python3 server.py >/tmp/translator-${TIMESTAMP}.log 2>&1 &
        sleep 3
        if lsof -i :18900 >/dev/null 2>&1; then
            log "Translator started successfully"
            add_status "translator_port" "started"
        else
            warn "Translator failed to start (reports will have [translation_pending])"
            add_status "translator_port" "failed"
        fi
    else
        warn "Translator service not found at ${TRANS_DIR}"
        add_status "translator_port" "not_found"
    fi
fi

# Check Whisper ASR (18886)
if lsof -i :18886 >/dev/null 2>&1; then
    log "Whisper ASR already running on port 18886"
    add_status "whisper_port" "running"
else
    warn "Whisper ASR not running (optional for this test)"
    add_status "whisper_port" "stopped"
fi

# Check XTTS (8020)
if lsof -i :8020 >/dev/null 2>&1; then
    log "XTTS already running on port 8020"
    add_status "xtts_port" "running"
else
    warn "XTTS not running (optional for this test)"
    add_status "xtts_port" "stopped"
fi

# ============================================================
# PHASE 3: VERIFY TEMPLATES & PDF HELPER
# ============================================================
info "Phase 3: Verifying templates & PDF helper..."

TPL_DIR="${SERVICES_ROOT}/reporting/templates"
BIN_DIR="${SERVICES_ROOT}/reporting/bin"

if [ -f "${TPL_DIR}/report.html" ] && [ -f "${TPL_DIR}/report.md" ]; then
    log "Templates exist"
    add_status "templates" "exist"
else
    warn "Templates missing (but already exist from previous check)"
    add_status "templates" "missing"
fi

if [ -f "${BIN_DIR}/render_pdf.js" ]; then
    if grep -q "printBackground:true" "${BIN_DIR}/render_pdf.js" && \
       grep -q "preferCSSPageSize:true" "${BIN_DIR}/render_pdf.js"; then
        log "PDF renderer exists with correct settings"
        add_status "pdf_renderer" "correct"
    else
        warn "PDF renderer missing required settings"
        add_status "pdf_renderer" "incorrect_settings"
    fi
else
    warn "PDF renderer missing"
    add_status "pdf_renderer" "missing"
fi

# ============================================================
# PHASE 4: VERIFY SERVER.JS
# ============================================================
info "Phase 4: Verifying server.js configuration..."

cd "$ORCH_DIR"

# Check package.json has type:module
if grep -q '"type".*:.*"module"' package.json; then
    log "package.json has type:module"
    add_status "esm_module" "true"
else
    warn "package.json missing type:module"
    add_status "esm_module" "false"
fi

# Check server.js structure
EXPRESS_JSON_COUNT=$(grep -c 'app\.use(express\.json' server.js || echo "0")
HEALTH_EXISTS=$(grep -c 'app\.get.*\/health' server.js || echo "0")
MOUNT_EXISTS=$(grep -c 'mountFinalizeAndProbes' server.js || echo "0")

if [ "$EXPRESS_JSON_COUNT" -eq 1 ]; then
    log "Single express.json middleware found"
    add_status "express_json" "single"
else
    warn "Multiple or missing express.json (found: ${EXPRESS_JSON_COUNT})"
    add_status "express_json" "count_${EXPRESS_JSON_COUNT}"
fi

if [ "$HEALTH_EXISTS" -ge 1 ]; then
    log "/health endpoint exists"
    add_status "health_endpoint" "exists"
else
    warn "/health endpoint missing"
    add_status "health_endpoint" "missing"
fi

if [ "$MOUNT_EXISTS" -eq 1 ]; then
    log "Routes mounted once"
    add_status "routes_mount" "single"
else
    warn "Routes mount count: ${MOUNT_EXISTS}"
    add_status "routes_mount" "count_${MOUNT_EXISTS}"
fi

# ============================================================
# PHASE 5: FIX ROUTES DEFAULT PATH
# ============================================================
info "Phase 5: Verifying routes file..."

ROUTES_FILE="${ORCH_DIR}/routes/finalize-probe.mjs"
if [ -f "$ROUTES_FILE" ]; then
    # Check if it has wrong default path
    if grep -q 'PROJECTS/CCRS/PSW-REPORTS' "$ROUTES_FILE" 2>/dev/null; then
        info "Fixing default path in routes file..."
        sed -i.bak "s|/Volumes/PROJECTS/CCRS/PSW-REPORTS|${REPORTS_ROOT}|g" "$ROUTES_FILE"
        log "Routes file path corrected"
        add_status "routes_path_fixed" "true"
    else
        log "Routes file path already correct"
        add_status "routes_path_fixed" "not_needed"
    fi
else
    err "Routes file missing at ${ROUTES_FILE}"
    add_status "routes_file" "missing"
    exit 1
fi

# ============================================================
# PHASE 6: START/RESTART ORCHESTRATOR
# ============================================================
info "Phase 6: Starting orchestrator..."

# Stop if running
if lsof -i :8787 >/dev/null 2>&1; then
    info "Stopping existing orchestrator..."
    lsof -ti :8787 | xargs kill -9 2>/dev/null || true
    sleep 2
fi

# Start orchestrator
info "Starting orchestrator..."
cd "$ORCH_DIR"
node server.js >/tmp/orchestrator-${TIMESTAMP}.log 2>&1 &
ORCH_PID=$!
sleep 4

# Verify it started
if lsof -i :8787 >/dev/null 2>&1; then
    log "Orchestrator running (PID: ${ORCH_PID})"
    add_status "orchestrator_started" "true"
    add_status "orchestrator_pid" "$ORCH_PID"
    
    # Test /health endpoint
    HEALTH_RESP=$(curl -sf http://127.0.0.1:8787/health 2>&1 || echo '{"error":"failed"}')
    if echo "$HEALTH_RESP" | grep -q '"status".*:.*"ok"\|"ok".*:.*true'; then
        log "/health endpoint responds correctly"
        add_status "health_check" "pass"
    else
        warn "/health endpoint response: ${HEALTH_RESP:0:100}"
        add_status "health_check" "unexpected_response"
    fi
else
    err "Orchestrator failed to start"
    add_status "orchestrator_started" "false"
    cat "/tmp/orchestrator-${TIMESTAMP}.log"
    exit 1
fi

# ============================================================
# PHASE 7: STRICT FINALIZATION SMOKE TEST
# ============================================================
echo ""
info "Phase 7: Running strict finalization smoke test..."
echo "─────────────────────────────────────────────────────────────"

SESSION_ID="smoke-${TIMESTAMP}"

# Create payload with French content
PAYLOAD=$(jq -n \
    --arg sid "$SESSION_ID" \
    --arg notes "Le patient était très calme et coopératif aujourd'hui" \
    '{
        sessionId: $sid,
        lang: "fr",
        client: {
            id: "C001",
            name: "Jean Dupont"
        },
        psw: {
            id: "P042",
            name: "Marie Laurent"
        },
        time: {
            started: "2024-11-04T09:00:00",
            finished: "2024-11-04T10:30:00"
        },
        language: "fr",
        dar: {
            data: "Le client était assis dans le salon",
            action: "Aide fournie pour les soins personnels",
            response: "Le client a coopéré et a exprimé sa gratitude"
        },
        adls: {
            personalCare: "Assistance complète",
            mobility: "Marcheur avec assistance",
            nutrition: {
                meal: "Déjeuner",
                intake: "75%",
                items: ["soupe", "sandwich", "fruit"]
            },
            continence: "Continent",
            mood: "Joyeux",
            social: "Engagé en conversation",
            safety: "Aucun problème"
        },
        observations: {
            vitals: {
                bp: "120/80",
                hr: "72",
                temp: "36.8",
                spo2: "98%"
            },
            medications: [{
                name: "Aspirine",
                dose: "81mg",
                time: "09:30",
                source: "Dispensé"
            }],
            pain: {
                scale: "2",
                location: "genou"
            }
        },
        followup: {
            notifyRN: false,
            reason: "",
            nextVisit: "2024-11-05"
        },
        notes: $notes
    }')

info "Sending finalization request with French content..."
echo "Payload preview: $(echo "$PAYLOAD" | jq -c '{sessionId, lang, notes}' 2>/dev/null)"

# Send request
RESP=$(curl -sf -w "\nHTTP_CODE:%{http_code}\n" \
    -X POST http://127.0.0.1:8787/report/finalize \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer ${ORCH_TOKEN}" \
    --data-binary "$PAYLOAD" 2>&1 || echo '{"error":"request_failed"}
HTTP_CODE:000')

HTTP_CODE=$(echo "$RESP" | grep "HTTP_CODE:" | cut -d: -f2)
BODY=$(echo "$RESP" | grep -v "HTTP_CODE:")

echo ""
if [ "$HTTP_CODE" = "200" ]; then
    log "Finalization returned HTTP 200"
    add_status "finalize_http" "200"
    
    # Parse response
    SUCCESS=$(echo "$BODY" | jq -r '.success // false' 2>/dev/null)
    JSON_PATH=$(echo "$BODY" | jq -r '.artifacts.json // ""' 2>/dev/null)
    
    if [ "$SUCCESS" = "true" ] && [ -n "$JSON_PATH" ] && [ -f "$JSON_PATH" ]; then
        log "Artifacts created at: $(dirname "$JSON_PATH")"
        add_status "artifacts_created" "true"
        add_status "artifacts_path" "$(dirname "$JSON_PATH")"
        
        # Verify English-only output
        echo ""
        info "Verifying English-only output..."
        
        # Check for French words that should be translated
        FRENCH_CHECK=$(grep -iE "était|très|calme|coopératif|aujourd'hui|client|assis|salon|fournie|soins|gratitude|complète|marcheur|déjeuner|soupe|sandwich|fruit|aucun|problème|joyeux|genou|dispensé" "$JSON_PATH" 2>/dev/null || echo "")
        
        if [ -z "$FRENCH_CHECK" ]; then
            log "✓ PASS: No French text detected in report.json"
            add_status "english_only" "pass"
        else
            warn "⚠ French text still present in report:"
            echo "$FRENCH_CHECK" | head -5
            add_status "english_only" "french_detected"
        fi
        
        # Check for translation_pending markers
        PENDING_CHECK=$(grep -c "\[translation_pending\]" "$JSON_PATH" 2>/dev/null || echo "0")
        if [ "$PENDING_CHECK" -gt 0 ]; then
            warn "Found ${PENDING_CHECK} [translation_pending] markers (translator offline)"
            add_status "translation_pending_count" "$PENDING_CHECK"
        else
            log "No [translation_pending] markers (translator working)"
            add_status "translation_pending_count" "0"
        fi
        
        # Show sample of output
        echo ""
        info "Sample translated content:"
        echo "─────────────────────────────────────────────────────────────"
        jq -r '. | "Client: \(.client.name)\nPSW: \(.psw.name)\nNotes: \(.notes // "N/A")\nDAR Data: \(.dar.data // "N/A")\nMood: \(.adls.mood // "N/A")"' "$JSON_PATH" 2>/dev/null || echo "Could not parse JSON"
        echo "─────────────────────────────────────────────────────────────"
        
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
        echo "Response: $BODY"
    fi
else
    err "Finalization failed with HTTP ${HTTP_CODE}"
    add_status "finalize_http" "$HTTP_CODE"
    echo "Response: ${BODY:0:500}"
fi

# ============================================================
# PHASE 8: WRITE STATUS JSON
# ============================================================
echo ""
info "Writing status to ${STATUS_JSON}..."

STATUS_DATA=$(echo "$STATUS_DATA" | jq --arg ts "$TIMESTAMP" '. + {
    timestamp: $ts,
    completed_at: (now | todate)
}')

echo "$STATUS_DATA" | jq . > "$STATUS_JSON"
log "Status written to ${STATUS_JSON}"

# ============================================================
# FINAL SUMMARY
# ============================================================
echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "   CCRS ULTIMATE Setup Complete"
echo "═══════════════════════════════════════════════════════════════"
echo ""

# Service status table
echo "SERVICE STATUS:"
printf "%-20s %-10s\n" "Service" "Status"
echo "─────────────────────────────────────────────────────────────"
printf "%-20s %-10s\n" "Orchestrator (8787)" "$(lsof -i :8787 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "Translator (18900)" "$(lsof -i :18900 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "Whisper ASR (18886)" "$(lsof -i :18886 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
printf "%-20s %-10s\n" "XTTS (8020)" "$(lsof -i :8020 >/dev/null 2>&1 && echo '✓ Running' || echo '✗ Stopped')"
echo ""

# Configuration
echo "CONFIGURATION:"
echo "  Reports: ${REPORTS_ROOT}"
echo "  Auth Token: $(mask_token "$ORCH_TOKEN")"
echo "  Status JSON: ${STATUS_JSON}"
echo ""

# Smoke test result
FINALIZE_STATUS=$(echo "$STATUS_DATA" | jq -r '.finalize_http // "unknown"')
ENGLISH_STATUS=$(echo "$STATUS_DATA" | jq -r '.english_only // "unknown"')

if [ "$FINALIZE_STATUS" = "200" ]; then
    if [ "$ENGLISH_STATUS" = "pass" ]; then
        log "✓ SMOKE TEST PASSED: English-only output confirmed"
    else
        warn "⚠ SMOKE TEST: Check output for translation issues"
    fi
else
    err "✗ SMOKE TEST FAILED: HTTP ${FINALIZE_STATUS}"
fi

echo ""
echo "Next steps:"
echo "  • Run: bash ccrs-report.sh (for detailed status)"
echo "  • View: cat ${STATUS_JSON} | jq ."
echo "  • Logs: tail -f /tmp/orchestrator-${TIMESTAMP}.log"
echo ""
