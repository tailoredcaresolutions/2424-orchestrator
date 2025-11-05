#!/bin/bash

# Restart Orchestrator Script
echo "Restarting CCRS Orchestrator..."

# Kill any existing process on port 8787
echo "Stopping existing orchestrator..."
lsof -ti :8787 | xargs kill -9 2>/dev/null || true
sleep 2

# Navigate to orchestrator directory
cd "/Volumes/AI/AI Services/speech-orchestrator-js"

# Start the orchestrator
echo "Starting orchestrator..."
nohup node server.js > orchestrator.log 2>&1 &

echo "Started with PID: $!"
sleep 3

# Test health endpoint
echo "Testing health endpoint..."
if curl -s http://127.0.0.1:8787/health | grep -q "ok"; then
    echo "✓ Orchestrator is running and healthy!"
else
    echo "✗ Orchestrator may not be responding properly"
    echo "Check orchestrator.log for errors"
fi

echo ""
echo "Test finalize endpoint with:"
echo 'curl -X POST http://127.0.0.1:8787/report/finalize \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer 179e5120498d3fff1d744b8f4a3ab817" \
  -d '\''{"sessionId":"test-'$(date +%s)'","language":"en","notes":"Patient était très calme. Test avec du français."}'\'
