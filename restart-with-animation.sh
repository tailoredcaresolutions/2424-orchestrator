#!/bin/bash
set -euo pipefail

# Restart orchestrator with new animation code

ORCH_DIR="/Volumes/AI/AI Services/speech-orchestrator-js"
PORT=8787

echo "🔄 Restarting orchestrator with animation updates..."

# Kill existing server
if lsof -i :${PORT} >/dev/null 2>&1; then
    echo "  → Stopping existing server on port ${PORT}..."
    lsof -ti :${PORT} | xargs kill -9 2>/dev/null || true
    sleep 2
fi

# Start new server
echo "  → Starting orchestrator..."
cd "$ORCH_DIR"
node server.js >/tmp/orchestrator-animation-$(date +%s).log 2>&1 &
PID=$!
sleep 3

# Verify it started
if lsof -i :${PORT} >/dev/null 2>&1; then
    echo "✅ Orchestrator running (PID: ${PID})"
    echo ""
    echo "Test endpoints:"
    echo "  • Health: curl -sf http://127.0.0.1:${PORT}/health | jq ."
    echo "  • Visemes: curl -sf http://127.0.0.1:${PORT}/test/visemes?duration=1000 | jq ."
    echo "  • UI: open http://127.0.0.1:${PORT}/avatar-test.html"
    echo ""
else
    echo "❌ Failed to start orchestrator"
    echo "Check logs: tail -f /tmp/orchestrator-animation-*.log"
    exit 1
fi
