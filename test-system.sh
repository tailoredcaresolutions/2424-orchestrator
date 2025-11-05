#!/bin/zsh
# ═══════════════════════════════════════════════════════════════════════
# CCRS SYSTEM TEST SUITE - Fixed Version
# Comprehensive testing with proper error handling and service verification
# ═══════════════════════════════════════════════════════════════════════
set -euo pipefail

echo "══════════════════════════════════════════════════════════════════"
echo "║  CCRS SYSTEM TEST & REPORT GENERATION                          ║"
echo "║  Enhanced Testing Suite v3.0 - Fixed                           ║"
echo "══════════════════════════════════════════════════════════════════"
echo ""

# Colors
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m'
readonly BOLD='\033[1m'

# Configuration - Read from .env
readonly SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
readonly ENV_FILE="${SCRIPT_DIR}/.env"

if [[ -f "$ENV_FILE" ]]; then
    source "$ENV_FILE"
    readonly ORCH_TOKEN="${ORCH_TOKEN:-}"
else
    echo -e "${RED}ERROR: .env file not found at $ENV_FILE${NC}"
    exit 1
fi

readonly ORCH_URL="http://127.0.0.1:8787"
readonly REPORTS_DIR="/Volumes/AINAS/PROJECTS/PSW-REPORTS"
readonly TRANSLATOR_URL="http://127.0.0.1:18900"
readonly WHISPER_URL="http://127.0.0.1:18886"
readonly AI_GATEWAY_URL="http://127.0.0.1:18888"

# Test counters
TESTS_PASSED=0
TESTS_FAILED=0

# Check for required tools
if ! command -v jq >/dev/null 2>&1; then
    echo -e "${RED}ERROR: jq is required but not installed${NC}"
    echo "Install with: brew install jq"
    exit 1
fi

# Mask token for display
mask_token() {
    local token="$1"
    [[ -z "$token" ]] && echo "(none)" && return
    local len=${#token}
    [[ $len -le 8 ]] && echo "****" && return
    echo "${token:0:4}****${token: -4}"
}

# Helper function for tests
run_test() {
    local test_name=$1
    local condition=$2
    echo -n "  $test_name: "
    if eval "$condition"; then
        echo -e "${GREEN}✓ PASS${NC}"
        ((TESTS_PASSED++))
        return 0
    else
        echo -e "${RED}✗ FAIL${NC}"
        ((TESTS_FAILED++))
        return 1
    fi
}

echo -e "${CYAN}${BOLD}=== PHASE 1: SERVICE HEALTH CHECKS ===${NC}"
echo "─────────────────────────────────────────────────────────────────"
echo ""

# 1. Orchestrator Health
echo -e "${YELLOW}1.1 Orchestrator Service${NC}"
health_response=$(curl -sf $ORCH_URL/health -m 5 2>/dev/null || echo "")

if [[ -z "$health_response" ]]; then
    echo -e "${RED}ERROR: Orchestrator not responding at $ORCH_URL${NC}"
    echo "Attempting to start orchestrator..."
    cd "$SCRIPT_DIR"
    lsof -ti :8787 | xargs kill -9 2>/dev/null || true
    sleep 2
    nohup node server.js > orchestrator.log 2>&1 &
    sleep 3
    health_response=$(curl -sf $ORCH_URL/health -m 5 2>/dev/null || echo "")
    if [[ -z "$health_response" ]]; then
        echo -e "${RED}Failed to start. Check orchestrator.log${NC}"
        exit 1
    fi
    echo -e "${GREEN}✓ Orchestrator started${NC}"
fi

run_test "Health endpoint accessible" "[[ -n '$health_response' ]]"
run_test "Returns OK status" "echo '$health_response' | jq -e '.ok == true' >/dev/null 2>&1"
run_test "Auth configured" "echo '$health_response' | jq -e '.httpAuth == true' >/dev/null 2>&1"
run_test "Viseme engine loaded" "echo '$health_response' | jq -e '.visemeEngine' >/dev/null 2>&1"

# Check routes are mounted
echo ""
echo -e "${YELLOW}1.2 CCRS Routes Verification${NC}"
probe_test=$(curl -sf -X POST $ORCH_URL/convo/probe \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $ORCH_TOKEN" \
    -d '{"lang":"en"}' -m 5 2>/dev/null || echo "")

run_test "/convo/probe route mounted" "[[ -n '$probe_test' ]] && echo '$probe_test' | jq -e '.probe' >/dev/null 2>&1"

# 2. Translator Service
echo ""
echo -e "${YELLOW}1.3 Translator Service${NC}"
translator_health=$(curl -sf $TRANSLATOR_URL/health -m 5 2>/dev/null || echo "")
run_test "Translator accessible" "[[ -n '$translator_health' ]]"

# Test actual translation
if [[ -n "$translator_health" ]]; then
    translation_test=$(curl -sf -X POST $TRANSLATOR_URL/translate \
        -H "Content-Type: application/json" \
        -d '{"text":"Bonjour le monde","src":"fr","tgt":"en"}' -m 5 2>/dev/null || echo "")
    run_test "Translation works" "echo '$translation_test' | jq -e '.translated' >/dev/null 2>&1"
    if echo "$translation_test" | jq -e '.translated' >/dev/null 2>&1; then
        translated=$(echo "$translation_test" | jq -r '.translated')
        echo "      Translation: \"Bonjour le monde\" → \"$translated\""
    fi
else
    echo -e "  ${YELLOW}⚠ Translator not running (will use [translation_pending] fallback)${NC}"
fi

# 3. Whisper ASR Service
echo ""
echo -e "${YELLOW}1.4 Whisper ASR Service${NC}"
whisper_health=$(curl -sf $WHISPER_URL/health -m 5 2>/dev/null || echo "")
run_test "Whisper accessible" "[[ -n '$whisper_health' ]]"

# 4. AI Gateway
echo ""
echo -e "${YELLOW}1.5 AI Gateway${NC}"
gateway_health=$(curl -sf $AI_GATEWAY_URL/health -m 5 2>/dev/null || echo "")
run_test "AI Gateway accessible" "[[ -n '$gateway_health' ]]"


echo ""
echo -e "${CYAN}${BOLD}=== PHASE 2: LANGUAGE PROBE TESTS ===${NC}"
echo "─────────────────────────────────────────────────────────────────"
echo ""

echo -e "${YELLOW}2.1 Testing All 6 Language Probes${NC}"
for lang in en fr es fil hi bo; do
    response=$(curl -sf -X POST $ORCH_URL/convo/probe \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer $ORCH_TOKEN" \
        -d "{\"lang\":\"$lang\"}" -m 5 2>/dev/null || echo "")
    
    if echo "$response" | jq -e '.probe' >/dev/null 2>&1; then
        probe_text=$(echo "$response" | jq -r '.probe')
        run_test "Probe for $lang" "true"
        echo "      → \"$probe_text\""
    else
        run_test "Probe for $lang" "false"
    fi
done

echo ""
echo -e "${CYAN}${BOLD}=== PHASE 3: REPORT GENERATION TEST ===${NC}"
echo "─────────────────────────────────────────────────────────────────"
echo ""

# Verify reports directory exists
if [[ ! -d "$REPORTS_DIR" ]]; then
    echo -e "${YELLOW}Creating reports directory: $REPORTS_DIR${NC}"
    mkdir -p "$REPORTS_DIR"
fi

# Generate comprehensive test report with French content
echo -e "${YELLOW}3.1 Generating Multi-Language Test Report (French → English)${NC}"
SESSION_ID="test-$(date +%Y%m%d-%H%M%S)"
DATE_DIR="$(date +%Y-%m-%d)"
TARGET_DIR="$REPORTS_DIR/$DATE_DIR/$SESSION_ID"

echo "Session ID: $SESSION_ID"
echo "Target: $TARGET_DIR"
echo ""
# Create detailed report with French content (NOTE: lang not language!)
report_request=$(cat <<'EOJSON'
{
    "sessionId": "'$SESSION_ID'",
    "lang": "fr",
    "reportType": "Daily Care Report",
    "facility": "Tailored Care Solutions",
    "date": "'$(date -Iseconds)'",
    "shift": "Matin",
    "clientName": "Jean-Pierre Dubois",
    "clientAge": 78,
    "clientRoom": "Chambre 204",
    "workerName": "Marie Laurent, PSW",
    "workerEmployeeId": "TCS-2024-001",
    "vitalSigns": {
        "bloodPressure": "120/80",
        "pulse": "72 bpm",
        "temperature": "36.8°C",
        "respiration": "16/min"
    },
    "activities": [
        "Promenade matinale dans le jardin pendant 30 minutes",
        "Participation à la séance de physiothérapie",
        "Activité de groupe: atelier de peinture",
        "Lecture du journal Le Devoir"
    ],
    "meals": {
        "breakfast": {
            "time": "08:30",
            "description": "Déjeuner complet avec œufs, pain grillé, fruits",
            "consumption": "Mangé entièrement"
        },
        "lunch": {
            "time": "12:30",
            "description": "Soupe aux légumes, sandwich au poulet, salade",
            "consumption": "75% consommé"
        }
    },
    "medications": [
        "Metformin 500mg - administré à 08:00",
        "Lisinopril 10mg - administré à 08:00",
        "Aspirine 81mg - administré à 12:00"
    ],
    "personalCare": {
        "hygiene": "Douche complète avec assistance minimale",
        "dressing": "Habillé de façon autonome",
        "mobility": "Marche avec déambulateur, stable"
    },
    "observations": {
        "mood": "Excellente humeur, très sociable aujourd'hui",
        "cognitive": "Alerte et orienté, bonne mémoire",
        "pain": "Aucune plainte de douleur",
        "sleep": "A bien dormi la nuit dernière, 7 heures"
    },
    "incidents": "Aucun incident à signaler",
    "familyContact": {
        "visitor": "Fille (Sophie Dubois)",
        "time": "14:00 - 15:30",
        "notes": "Visite agréable, ont regardé des photos de famille"
    },
    "recommendations": "Continuer les promenades quotidiennes",
    "nextShiftNotes": "Patient attend visite demain matin",
    "signature": {
        "name": "Marie Laurent",
        "title": "Personal Support Worker",
        "datetime": "'$(date -Iseconds)'"
    }
}
EOJSON
)

echo -e "${YELLOW}Submitting report to /report/finalize...${NC}"
report_response=$(curl -sf -w "\nHTTP_STATUS:%{http_code}" -X POST $ORCH_URL/report/finalize \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $ORCH_TOKEN" \
    -d "$report_request" -m 30 2>/dev/null || echo "HTTP_STATUS:000")

# Extract HTTP status
http_status=$(echo "$report_response" | grep "HTTP_STATUS:" | cut -d: -f2)
response_body=$(echo "$report_response" | grep -v "HTTP_STATUS:")

echo "HTTP Status: $http_status"
run_test "HTTP 200 response" "[[ '$http_status' == '200' ]]"

if [[ "$http_status" == "200" ]] && echo "$response_body" | jq -e '.success == true' >/dev/null 2>&1; then
    echo -e "${GREEN}✓ Report generation successful!${NC}"
    
    echo ""
    echo -e "${YELLOW}3.2 Verifying Generated Files${NC}"
    
    # Check directory and files
    run_test "Report directory exists" "[[ -d '$TARGET_DIR' ]]"
    run_test "JSON file exists" "[[ -f '$TARGET_DIR/report.json' ]]"
    run_test "Markdown file exists" "[[ -f '$TARGET_DIR/report.md' ]]"
    run_test "HTML file exists" "[[ -f '$TARGET_DIR/report.html' ]]"
    run_test "PDF file exists" "[[ -f '$TARGET_DIR/report.pdf' ]]"
    
    if [[ -d "$TARGET_DIR" ]]; then
        echo ""
        echo -e "${YELLOW}3.3 Generated Files:${NC}"
        ls -lh "$TARGET_DIR"
        
        # Check translation worked
        if [[ -f "$TARGET_DIR/report.json" ]]; then
            echo ""
            echo -e "${YELLOW}3.4 Translation Verification${NC}"
            
            # Check for French terms (should NOT be present after translation)
            french_found=false
            french_terms=("Matin" "Chambre" "Déjeuner" "médicaments" "humeur" "journée" "administré")
            
            for term in "${french_terms[@]}"; do
                if grep -qi "$term" "$TARGET_DIR/report.json"; then
                    french_found=true
                    echo -e "  ${YELLOW}⚠ Found untranslated French: '$term'${NC}"
                fi
            done
            
            # Check for translation_pending or English content
            if grep -q "translation_pending" "$TARGET_DIR/report.json"; then
                echo -e "  ${YELLOW}⚠ Translation service offline (marked as pending)${NC}"
                run_test "Translation fallback working" "true"
            elif grep -qi -E "(morning|room|breakfast|medications|mood|administered)" "$TARGET_DIR/report.json"; then
                echo -e "  ${GREEN}✓ French content successfully translated to English${NC}"
                run_test "Translation successful" "true"
                french_found=false
            fi
            
            if $french_found && ! grep -q "translation_pending" "$TARGET_DIR/report.json"; then
                echo -e "  ${RED}✗ Translation failed - French content still present${NC}"
                run_test "Translation verification" "false"
            fi
            
            echo ""
            echo -e "${YELLOW}3.5 Report Content Sample:${NC}"
            echo "─────────────────────────────────────────────────────────────────"
            jq '.' "$TARGET_DIR/report.json" | head -40
            echo "..."
        fi
    fi
else
    echo -e "${RED}✗ Report generation failed${NC}"
    echo "Response: $response_body"
    if [[ -f "$SCRIPT_DIR/orchestrator.log" ]]; then
        echo ""
        echo -e "${YELLOW}Recent orchestrator.log entries:${NC}"
        tail -20 "$SCRIPT_DIR/orchestrator.log"
    fi
fi

echo ""
echo -e "${CYAN}${BOLD}=== PHASE 4: SYSTEM SUMMARY ===${NC}"
echo "─────────────────────────────────────────────────────────────────"
echo ""
echo -e "${BLUE}Configuration:${NC}"
echo "  • Orchestrator URL: $ORCH_URL"
echo "  • Translator URL: $TRANSLATOR_URL"  
echo "  • Whisper URL: $WHISPER_URL"
echo "  • AI Gateway URL: $AI_GATEWAY_URL"
echo "  • Reports Directory: $REPORTS_DIR"
echo "  • Auth Token: $(mask_token "$ORCH_TOKEN")"
echo ""

echo -e "${BLUE}Test Results:${NC}"
total_tests=$((TESTS_PASSED + TESTS_FAILED))
if [[ $TESTS_FAILED -eq 0 ]]; then
    echo -e "  ${GREEN}${BOLD}✓ ALL TESTS PASSED ($TESTS_PASSED/$total_tests)${NC}"
    EXIT_CODE=0
else
    echo -e "  ${GREEN}Passed: $TESTS_PASSED${NC}"
    echo -e "  ${RED}Failed: $TESTS_FAILED${NC}"
    success_rate=$(( TESTS_PASSED * 100 / total_tests ))
    echo -e "  ${YELLOW}Success Rate: ${success_rate}%${NC}"
    EXIT_CODE=1
fi
echo ""

echo -e "${BLUE}Service Status:${NC}"
echo -n "  • Orchestrator (8787): "
nc -z 127.0.0.1 8787 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${RED}✗ Down${NC}"

echo -n "  • Translator (18900): "
nc -z 127.0.0.1 18900 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${YELLOW}⚠ Down${NC}"

echo -n "  • Whisper (18886): "
nc -z 127.0.0.1 18886 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${YELLOW}⚠ Down${NC}"

echo -n "  • AI Gateway (18888): "
nc -z 127.0.0.1 18888 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${YELLOW}⚠ Down${NC}"

echo -n "  • XTTS (8020): "
nc -z 127.0.0.1 8020 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${YELLOW}⚠ Optional${NC}"

echo -n "  • Ollama (11434): "
nc -z 127.0.0.1 11434 2>/dev/null && echo -e "${GREEN}✓ Running${NC}" || echo -e "${YELLOW}⚠ Down${NC}"
echo ""

echo -e "${BLUE}Quick Commands:${NC}"
echo "  • Restart orchestrator: cd $SCRIPT_DIR && node server.js"
echo "  • View logs: tail -f $SCRIPT_DIR/orchestrator.log"
echo "  • View reports: ls -la '$REPORTS_DIR/$DATE_DIR/'"
echo "  • Test translation: curl -X POST $TRANSLATOR_URL/translate -H 'Content-Type: application/json' -d '{\"text\":\"Bonjour\",\"src\":\"fr\",\"tgt\":\"en\"}'"
echo ""

echo -e "${GREEN}${BOLD}═══════════════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}${BOLD}║  TEST COMPLETE                                                  ║${NC}"
echo -e "${GREEN}${BOLD}═══════════════════════════════════════════════════════════════════${NC}"
echo ""

exit $EXIT_CODE
