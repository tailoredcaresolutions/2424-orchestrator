#!/bin/bash

echo "=== Fixing Speech Orchestrator Setup ==="

# Install handlebars
echo "Installing handlebars..."
cd "/Volumes/AI/AI Services/speech-orchestrator-js"
npm install handlebars

# Restart LaunchAgent
echo "Restarting LaunchAgent..."
launchctl load ~/Library/LaunchAgents/com.tcs.orchestrator-js.plist
launchctl start com.tcs.orchestrator-js

# Wait a moment for server to start
sleep 2

# Test the endpoint
echo "Testing /report/finalize endpoint..."
curl -X POST http://127.0.0.1:8787/report/finalize \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer 179e5120498d3fff1d744b8f4a3ab817" \
  -d '{"sessionId":"test123","language":"en","client":"Test Client","caregiver":"Test PSW","notes":"Test report"}'

echo -e "\n=== Done! Check output above for success ==="
