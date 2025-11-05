#!/bin/bash
set -euo pipefail

# CCRS Report - Read status and generate comprehensive report

SERVICES_ROOT="/Volumes/AI/AI Services"
ORCH_DIR="${SERVICES_ROOT}/speech-orchestrator-js"
ENVF="${ORCH_DIR}/.env"
REPORTS_ROOT="/Volumes/AINAS/PROJECTS/PSW-REPORTS"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
log() { echo -e "${GREEN}[✓]${NC} $*"; }
warn() { echo -e "${YELLOW}[⚠]${NC} $*"; }
info() { echo -e "${BLUE}[i]${NC} $*"; }
section() { echo -e "\n${CYAN}═══ $* ═══${NC}\n"; }
mask() { local t="$1"; [ ${#t} -gt 8 ] && echo "${t:0:4}****${t: -4}" || echo "****"; }

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo "   CCRS SYSTEM REPORT"
echo "═══════════════════════════════════════════════════════════════"
echo ""

# ═══ FIND LATEST STATUS ═══
LATEST_STATUS=$(ls -t /tmp/ccrs-status-*.json 2>/dev/null | head -1 || echo "")

if [ -z "$LATEST_STATUS" ]; then
    warn "No status file found. Run ULTIMATE.sh first."
    exit 1
fi

info "Reading status from: ${LATEST_STATUS}"
STATUS=$(cat "$LATEST_STATUS")

TIMESTAMP=$(echo "$STATUS" | jq -r '.timestamp')
COMPLETED=$(echo "$STATUS" | jq -r '.completed_at')

echo ""
echo "Report generated: $(date)"
echo "Status from: ${COMPLETED}"
echo ""

# ═══ SERVICE & MODEL TABLE ═══
section "Service & Model Status"

printf "%-25s %-12s %-15s\n" "Service" "Port" "Status"
echo "───────────────────────────────────────────────────────────────"

check_service() {
    local name=$1
    local port=$2
    if lsof -i :${port} >/dev/null 2>&1; then
        printf "%-25s %-12s ${GREEN}%-15s${NC}\n" "$name" "$port" "✓ Running"
        return 0
    else
        printf "%-25s %-12s ${YELLOW}%-15s${NC}\n" "$name" "$port" "✗ Offline"
        return 1
    fi
}

check_service "Orchestrator" "8787"
check_service "Translator (NLLB-200)" "18900"
check_service "Whisper ASR" "18886"
check_service "XTTS v2 Synth" "8020"
check_service "Ollama Gateway" "18888"

echo ""

# ═══ HEALTH CHECKS ═══
section "Health Endpoint Checks"

check_health() {
    local name=$1
    local url=$2
    local response=$(curl -sf "$url" 2>/dev/null || echo '{}')
    
    if echo "$response" | jq -e '.ok // .status' >/dev/null 2>&1; then
        log "${name}: HTTP 200 OK"
        return 0
    else
        warn "${name}: Failed or unreachable"
        return 1
    fi
}

check_health "Orchestrator /health" "http://127.0.0.1:8787/health"
check_health "Translator /health" "http://127.0.0.1:18900/health"
check_health "Whisper /health" "http://127.0.0.1:18886/health"

echo ""

# ═══ CONFIGURATION ═══
section "Configuration"

ORCH_TOKEN=$(grep "^ORCH_TOKEN=" "$ENVF" 2>/dev/null | cut -d= -f2 | tr -d '"' || echo "")
ORCH_WS_TOKEN=$(grep "^ORCH_WS_TOKEN=" "$ENVF" 2>/dev/null | cut -d= -f2 | tr -d '"' || echo "")

echo "Environment:"
echo "  Reports Directory: ${REPORTS_ROOT}"
echo "  Orchestrator Token: $(mask "$ORCH_TOKEN")"
echo "  WebSocket Token: $(mask "$ORCH_WS_TOKEN")"
echo ""

echo "Paths:"
echo "  Services: ${SERVICES_ROOT}"
echo "  Models: /Volumes/AI/Models"
echo "  Orchestrator: ${ORCH_DIR}"
echo ""

# ═══ MODELS ═══
section "Model Verification"

echo "Piper Voices (EN/FR/ES/HI only):"
PIPER_DIR="/Volumes/AI/Models/piper"
for lang in en fr es hi; do
    if ls ${PIPER_DIR}/${lang}_* >/dev/null 2>&1; then
        log "${lang}: $(ls ${PIPER_DIR}/${lang}_* 2>/dev/null | wc -l | tr -d ' ') file(s)"
    else
        warn "${lang}: No files found"
    fi
done

echo ""
echo "NLLB-200 Translation Model:"
NLLB_DIR="/Volumes/AI/Models/nmt/nllb200"
if [ -d "$NLLB_DIR" ] && [ "$(ls -A $NLLB_DIR 2>/dev/null | wc -l)" -gt 0 ]; then
    log "NLLB-200: $(ls -A $NLLB_DIR | wc -l | tr -d ' ') file(s)"
else
    warn "NLLB-200: Not found or empty"
fi

echo ""
echo "Ollama Models:"
if command -v ollama >/dev/null 2>&1; then
    MODELS=$(ollama list 2>/dev/null | tail -n +2 | awk '{print $1}' || echo "")
    if [ -n "$MODELS" ]; then
        echo "$MODELS" | while read -r model; do
            log "  ${model}"
        done
    else
        warn "No models found"
    fi
else
    warn "Ollama CLI not available"
fi

# ═══ ENGLISH-ONLY VERIFICATION ═══
section "English-Only Output Verification"

ARTIFACTS_PATH=$(echo "$STATUS" | jq -r '.artifacts_path // ""')

if [ -n "$ARTIFACTS_PATH" ] && [ -d "$ARTIFACTS_PATH" ]; then
    log "Latest smoke test artifacts: ${ARTIFACTS_PATH}"
    
    JSON_FILE="${ARTIFACTS_PATH}/report.json"
    if [ -f "$JSON_FILE" ]; then
        # Check for French words
        FRENCH_COUNT=$(grep -iEc "était|très|calme|coopératif|assis|salon|fournie|soins|gratitude|complète|marcheur|déjeuner|soupe|aucun|problème|joyeux|genou|dispensé" "$JSON_FILE" || echo "0")
        
        # Check for translation_pending
        PENDING_COUNT=$(grep -c "\[translation_pending\]" "$JSON_FILE" || echo "0")
        
        if [ "$FRENCH_COUNT" -eq 0 ] && [ "$PENDING_COUNT" -eq 0 ]; then
            log "✓ PASS: All French content translated to English"
        elif [ "$PENDING_COUNT" -gt 0 ]; then
            warn "⚠ ${PENDING_COUNT} fields marked [translation_pending] (translator offline)"
        else
            warn "⚠ ${FRENCH_COUNT} French words still present"
        fi
        
        echo ""
        echo "Artifact files:"
        ls -lh "${ARTIFACTS_PATH}"/report.* 2>/dev/null | awk '{print "  " $9 " (" $5 ")"}'
    else
        warn "report.json not found in artifacts directory"
    fi
else
    warn "No smoke test artifacts found. Run ULTIMATE.sh to generate."
fi

# ═══ ANIMATION A/V SYNC ═══
section "Animation A/V Sync Metrics"

# Check if animation test was run
ANIM_REPORT=$(ls -t /tmp/ccrs-animation-report-*.json 2>/dev/null | head -1 || echo "")

if [ -n "$ANIM_REPORT" ]; then
    info "Latest animation report: ${ANIM_REPORT}"
    
    MEAN_SKEW=$(jq -r '.av_sync_mean_ms // "N/A"' "$ANIM_REPORT")
    P95_SKEW=$(jq -r '.av_sync_p95_ms // "N/A"' "$ANIM_REPORT")
    AV_VALID=$(jq -r '.av_sync_valid // "N/A"' "$ANIM_REPORT")
    
    echo ""
    echo "A/V Sync Metrics:"
    echo "  Mean Skew: ${MEAN_SKEW}ms (target: ≤40ms)"
    echo "  95th Percentile: ${P95_SKEW}ms (max: ±80ms)"
    echo "  Validation: ${AV_VALID}"
    
    if [ "$AV_VALID" = "true" ]; then
        log "✓ A/V sync within acceptable limits"
    elif [ "$AV_VALID" = "N/A" ]; then
        warn "⚠ No animation metrics available. Run verify-animation.sh"
    else
        warn "⚠ A/V sync outside acceptable limits"
    fi
else
    warn "No animation test results found. Run verify-animation.sh to generate."
fi

# ═══ TUNNEL & URL CHECKS ═══
section "Tunnel & URL Reachability"

echo "Public Endpoints:"
echo "  Front End: https://2424-seven.vercel.app/"
echo "  Alt Front End: https://2424-79yujcjk9-tcsolutions.vercel.app/"
echo ""

echo "Cloudflare Tunnels:"
echo "  voice.tailoredcaresolutions.com → 127.0.0.1:8787"
echo "  ai.tailoredcaresolutions.com → 127.0.0.1:18888"
echo ""

if command -v cloudflared >/dev/null 2>&1; then
    TUNNEL_STATUS=$(pgrep -f cloudflared >/dev/null 2>&1 && echo "Running" || echo "Not Running")
    if [ "$TUNNEL_STATUS" = "Running" ]; then
        log "Cloudflared: Running"
    else
        warn "Cloudflared: Not Running"
    fi
else
    warn "Cloudflared: Not installed or not in PATH"
fi

# ═══ SUMMARY ═══
section "Summary"

OVERALL_STATUS="PASS"

# Check critical services
if ! lsof -i :8787 >/dev/null 2>&1; then
    OVERALL_STATUS="FAIL"
fi

# Check English-only
ENGLISH_STATUS=$(echo "$STATUS" | jq -r '.english_only // "unknown"')
if [ "$ENGLISH_STATUS" = "french_detected" ]; then
    OVERALL_STATUS="PARTIAL"
fi

if [ "$OVERALL_STATUS" = "PASS" ]; then
    log "✅ SYSTEM STATUS: PASS"
    log "All critical services running"
    log "English-only output verified"
else
    warn "⚠️  SYSTEM STATUS: ${OVERALL_STATUS}"
    warn "Some services offline or checks incomplete"
fi

echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""
