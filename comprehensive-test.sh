#!/bin/zsh
# ═══════════════════════════════════════════════════════════════════════
# CCRS COMPREHENSIVE SYSTEM TEST - Fixed Version
# Tests all 6 language probes and French→English translation pipeline
# ═══════════════════════════════════════════════════════════════════════
set -euo pipefail

# Colors
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'
readonly BOLD='\033[1m'

# Configuration - Read from .env
readonly SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
readonly ENV_FILE="${SCRIPT_DIR}/.env"

if [[ -f "$ENV_FILE" ]]; then
    source "$ENV_FILE"
    readonly AUTH_TOKEN="${ORCH_TOKEN:-}"
else
    echo -e "${RED}ERROR: .env file not found at $ENV_FILE${NC}"
    exit 1
fi

readonly BASE="http://127.0.0.1:8787"
readonly TRANSLATOR_URL="http://127.0.0.1:18900"
readonly REPORTS_DIR="/Volumes/AINAS/PROJECTS/PSW-REPORTS"

# Check for jq
if ! command -v jq >/dev/null 2>&1; then
    echo -e "${RED}ERROR: jq is required but not installed${NC}"
    echo "Install with: brew install jq"
    exit 1
fi

echo "══════════════════════════════════════════════════════════════════"
echo "║  CCRS COMPREHENSIVE SYSTEM TEST - Fixed                        ║"
echo "══════════════════════════════════════════════════════════════════"
echo ""
# Test 1: Health check (no auth)
echo -e "${BLUE}${BOLD}Test 1: Health Endpoint (NO AUTH REQUIRED)${NC}"
echo "──────────────────────────────────────────────────────────────────"
HEALTH=$(curl -sf $BASE/health -m 5 2>/dev/null || echo "")

if [[ -n "$HEALTH" ]]; then
    echo "$HEALTH" | jq '.'
    if echo "$HEALTH" | jq -e '.ok == true' >/dev/null 2>&1; then
        echo -e "${GREEN}✓ PASS: Health endpoint working${NC}"
    else
        echo -e "${RED}✗ FAIL: Health endpoint returned unexpected response${NC}"
        exit 1
    fi
else
    echo -e "${RED}✗ FAIL: Health endpoint not reachable${NC}"
    exit 1
fi
echo ""

# Test 2: All 6 language probes
echo -e "${BLUE}${BOLD}Test 2: Language Probes (All 6 Languages)${NC}"
echo "──────────────────────────────────────────────────────────────────"
LANG_TESTS_PASSED=0
LANG_TESTS_FAILED=0

for LANG in en fr es fil hi bo; do
    echo -n "Testing $LANG probe... "
    PROBE=$(curl -sf -X POST $BASE/convo/probe \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer $AUTH_TOKEN" \
        -d "{\"lang\":\"$LANG\"}" -m 5 2>/dev/null || echo "")
    
    if echo "$PROBE" | jq -e '.probe' >/dev/null 2>&1; then
        PROBE_TEXT=$(echo "$PROBE" | jq -r '.probe')
        echo -e "${GREEN}✓ PASS${NC}: \"$PROBE_TEXT\""
        ((LANG_TESTS_PASSED++))
    else
        echo -e "${RED}✗ FAIL${NC}"
        echo "Response: $PROBE"
        ((LANG_TESTS_FAILED++))
    fi
done

echo ""
echo "Language probes: $LANG_TESTS_PASSED passed, $LANG_TESTS_FAILED failed"
echo ""
# Test 3: French→English translation pipeline
echo -e "${BLUE}${BOLD}Test 3: French→English Translation Pipeline${NC}"
echo "──────────────────────────────────────────────────────────────────"
echo -n "Checking translator service on port 18900... "
if nc -z 127.0.0.1 18900 2>/dev/null; then
    echo -e "${GREEN}✓ Running${NC}"
    
    # Test actual translation
    TRANS_TEST=$(curl -sf -X POST $TRANSLATOR_URL/translate \
        -H "Content-Type: application/json" \
        -d '{"text":"Le patient était calme","src":"fr","tgt":"en"}' -m 5 2>/dev/null || echo "")
    
    if echo "$TRANS_TEST" | jq -e '.translated' >/dev/null 2>&1; then
        TRANSLATED=$(echo "$TRANS_TEST" | jq -r '.translated')
        echo -e "${GREEN}✓ Translation works${NC}: \"Le patient était calme\" → \"$TRANSLATED\""
    else
        echo -e "${YELLOW}⚠ Translation service responded but format unexpected${NC}"
    fi
else
    echo -e "${YELLOW}✗ NOT RUNNING${NC}"
    echo "  Start with: cd /Volumes/AI/AI Services/nmt-translator && ./start-production.sh"
    echo "  Reports will use [translation_pending] fallback"
fi
echo ""

# Test 4: Generate French test report
echo -e "${BLUE}${BOLD}Test 4: Generate French Report (Must Output English)${NC}"
echo "──────────────────────────────────────────────────────────────────"
TEST_SESSION="test-fr-$(date +%s)"
DATE_STR=$(date +%Y-%m-%d)

echo "Session ID: $TEST_SESSION"
echo "Date: $DATE_STR"
echo ""

# CRITICAL: Use "lang" not "language"!
REPORT_DATA=$(cat <<EOJSON
{
  "sessionId": "$TEST_SESSION",
  "lang": "fr",
  "clientName": "Jean Dupont",
  "workerName": "Marie Laurent",
  "date": "$DATE_STR",
  "shift": "Matin",
  "conversationSummary": "Le patient était très calme et coopératif aujourd'hui. Il a bien mangé son déjeuner et a participé aux activités de groupe.",
  "activities": [
    "Marche dans le parc",
    "Jeux de cartes", 
    "Lecture du journal"
  ],
  "vitalSigns": {
    "bloodPressure": "120/80",
    "temperature": "37.0°C",
    "notes": "Tous les signes vitaux sont normaux"
  },
  "concerns": [
    "Légère difficulté à se souvenir des noms",
    "A demandé de l'aide pour s'habiller"
  ],
  "medications": [
    "Metformin 500mg administré",
    "Aspirine 81mg administré"
  ],
  "recommendations": "Continuer les activités sociales quotidiennes"
}
EOJSON
)

echo "Submitting French report to /report/finalize..."
RESULT=$(curl -sf -w "\nHTTP_STATUS:%{http_code}" -X POST $BASE/report/finalize \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $AUTH_TOKEN" \
    -d "$REPORT_DATA" -m 30 2>/dev/null || echo "HTTP_STATUS:000")

# Extract status
HTTP_STATUS=$(echo "$RESULT" | grep "HTTP_STATUS:" | cut -d: -f2)
RESULT_BODY=$(echo "$RESULT" | grep -v "HTTP_STATUS:")

echo "HTTP Status: $HTTP_STATUS"

if [[ "$HTTP_STATUS" == "200" ]] && echo "$RESULT_BODY" | jq -e '.success == true' >/dev/null 2>&1; then
    echo -e "${GREEN}✓ Report generated successfully${NC}"
    
    # Extract artifact paths
    JSON_PATH=$(echo "$RESULT_BODY" | jq -r '.artifacts.json')
    MD_PATH=$(echo "$RESULT_BODY" | jq -r '.artifacts.md')
    HTML_PATH=$(echo "$RESULT_BODY" | jq -r '.artifacts.html')
    PDF_PATH=$(echo "$RESULT_BODY" | jq -r '.artifacts.pdf')
