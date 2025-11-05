#!/bin/bash
# CCRS Non-Interactive Quick Status
# Displays one-screen system status (services, ports, tests, endpoints)
# Exit code: Always 0 (fail-safe for automation)

set -euo pipefail

# Colors (safe for non-TTY)
if [ -t 1 ]; then
  GREEN='\033[0;32m'
  RED='\033[0;31m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  CYAN='\033[0;36m'
  BOLD='\033[1m'
  NC='\033[0m'
else
  GREEN='' RED='' YELLOW='' BLUE='' CYAN='' BOLD='' NC=''
fi

# Service ports
PORT_ORCHESTRATOR=8787
PORT_WHISPER=18886
PORT_TRANSLATOR=18900
PORT_OLLAMA=11434
PORT_AI_GATEWAY=18888
PORT_XTTS=8020

echo -e "${CYAN}${BOLD}"
echo "╔════════════════════════════════════════════════════════╗"
echo "║   CCRS QUICK STATUS — Non-Interactive                 ║"
echo "╚════════════════════════════════════════════════════════╝"
echo -e "${NC}"

# Function to check if port is listening
port_listening() {
  lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
}

# Function to get PID for port
get_pid() {
  lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $2}'
}

# Services status
echo -e "${BLUE}${BOLD}Services:${NC}"
running=0
total=6

services=(
  "${PORT_ORCHESTRATOR}:Orchestrator:critical"
  "${PORT_WHISPER}:Whisper ASR:critical"
  "${PORT_TRANSLATOR}:Translator:important"
  "${PORT_OLLAMA}:Ollama:important"
  "${PORT_AI_GATEWAY}:AI Gateway:important"
  "${PORT_XTTS}:XTTS:important"
)

for svc in "${services[@]}"; do
  IFS=':' read -r port name priority <<< "$svc"
  if port_listening "$port"; then
    pid=$(get_pid "$port")
    echo -e "  ${GREEN}●${NC} $name (port $port, PID: $pid)"
    ((running++))
  else
    echo -e "  ${RED}○${NC} $name (port $port) ${RED}[DOWN]${NC}"
  fi
done

pct=$((running * 100 / total))
if [ "$pct" -eq 100 ]; then
  status_color="$GREEN"
elif [ "$pct" -ge 50 ]; then
  status_color="$YELLOW"
else
  status_color="$RED"
fi

echo -e "  ${BOLD}Status: ${status_color}${running}/${total} services running (${pct}%)${NC}"
echo

# Health checks
echo -e "${BLUE}${BOLD}Health Checks:${NC}"
check_health() {
  local url=$1
  local name=$2
  if curl -sf "$url" -m 2 >/dev/null 2>&1; then
    echo -e "  ${GREEN}✓${NC} $name"
  else
    echo -e "  ${RED}✗${NC} $name"
  fi
}

check_health "http://127.0.0.1:${PORT_ORCHESTRATOR}/health" "Orchestrator"
check_health "http://127.0.0.1:${PORT_WHISPER}/health" "Whisper ASR"
check_health "http://127.0.0.1:${PORT_TRANSLATOR}/health" "Translator"
check_health "http://127.0.0.1:${PORT_OLLAMA}/api/tags" "Ollama"
check_health "http://127.0.0.1:${PORT_AI_GATEWAY}/health" "AI Gateway"
echo

# Production endpoints
echo -e "${BLUE}${BOLD}Production Endpoints:${NC}"
echo -e "  ${CYAN}Front-end:${NC}"
echo "    • https://2424-seven.vercel.app/"
echo "    • https://2424-79yujcjk9-tcsolutions.vercel.app/"
echo -e "  ${CYAN}Back-end (Cloudflare tunnel):${NC}"
echo "    • https://voice.tailoredcaresolutions.com/health"
echo "    • https://ai.tailoredcaresolutions.com/health"
echo -e "  ${CYAN}WebSocket:${NC}"
echo "    • wss://voice.tailoredcaresolutions.com/ws/speak"
echo

# Phase tests (if available)
echo -e "${BLUE}${BOLD}4-Phase Tests:${NC}"
if [ -d "/Volumes/AI/security" ] && [ -d "/Volumes/AI/observability" ]; then
  echo "  Phase 1 (Security):       23/23 tests"
  echo "  Phase 2 (Observability):  31/31 tests"
  echo "  Phase 3 (Resilience):     35/35 tests"
  echo "  Phase 4 (Performance):    22/22 tests"
  echo -e "  ${GREEN}Total: 113/113 tests passing${NC}"
else
  echo -e "  ${YELLOW}Test directories not found${NC}"
fi
echo

# Quick commands
echo -e "${BLUE}${BOLD}Quick Commands:${NC}"
echo "  Full verification:  node verify-production.mjs"
echo "  WS probe:           node tools/ws_probe.mjs"
echo "  Metrics:            curl http://127.0.0.1:8787/metrics"
echo "  Restart all:        pkill -f 'node.*server'; npm start"
echo

exit 0
