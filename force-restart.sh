#!/bin/bash

# CCRS Orchestrator Force Restart Script
# This script forcefully restarts the orchestrator, clearing any port conflicts

echo "=========================================="
echo "CCRS ORCHESTRATOR FORCE RESTART"
echo "=========================================="

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration
ORCH_DIR="/Volumes/AI/AI Services/speech-orchestrator-js"
PORT=8787

echo -e "\n${YELLOW}Step 1: Stopping existing processes...${NC}"

# Method 1: Kill by port
echo "  Attempting to kill process on port $PORT..."
lsof -ti :$PORT 2>/dev/null | while read pid; do
    echo "  Killing PID: $pid"
    kill -9 $pid 2>/dev/null
done

# Method 2: Kill any node processes running server.js
echo "  Killing any node server.js processes..."
pkill -9 -f "node.*server\.js" 2>/dev/null || true
pkill -9 -f "node.*server-fixed\.js" 2>/dev/null || true

# Method 3: Kill any process with orchestrator in name
pkill -9 -f "orchestrator" 2>/dev/null || true

# Wait for port to be freed
sleep 3

# Verify port is free
echo -e "\n${YELLOW}Step 2: Verifying port is free...${NC}"
if lsof -i :$PORT >/dev/null 2>&1; then
    echo -e "  ${RED}✗ Port $PORT still in use!${NC}"
    echo "  Attempting more aggressive cleanup..."
    
    # Try to find what's using the port
    echo "  Process using port:"
    lsof -i :$PORT
    
    # Force kill anything on the port
    for i in {1..3}; do
        lsof -ti :$PORT | xargs kill -9 2>/dev/null || true
        sleep 1
    done
    
    if lsof -i :$PORT >/dev/null 2>&1; then
        echo -e "  ${RED}ERROR: Cannot free port $PORT${NC}"
        echo "  Manual intervention required. Try:"
        echo "    sudo lsof -i :$PORT"
        echo "    sudo kill -9 <PID>"
        exit 1
    fi
fi

echo -e "  ${GREEN}✓ Port $PORT is free${NC}"

# Navigate to orchestrator directory
cd "$ORCH_DIR"

# Check package.json has type module
echo -e "\n${YELLOW}Step 3: Checking configuration...${NC}"
if ! grep -q '"type".*"module"' package.json; then
    echo -e "  ${YELLOW}Adding ESM module type to package.json...${NC}"
    # Backup and fix package.json
    cp package.json package.json.bak
    if command -v jq >/dev/null 2>&1; then
        jq '. + {"type": "module"}' package.json.bak > package.json
    else
        # Manual fix without jq
        sed -i.bak '/"private":/a\  "type": "module",' package.json
    fi
fi
echo -e "  ${GREEN}✓ package.json configured for ESM${NC}"

# Check if node_modules exists
if [ ! -d "node_modules" ]; then
    echo -e "  ${YELLOW}Installing dependencies...${NC}"
    npm install
fi

# Clear log file
echo -e "\n${YELLOW}Step 4: Clearing old logs...${NC}"
> orchestrator.log
echo -e "  ${GREEN}✓ Log file cleared${NC}"

# Start the orchestrator
echo -e "\n${YELLOW}Step 5: Starting orchestrator...${NC}"

# Check which server file to use
if [ -f "server-fixed.js" ]; then
    echo "  Using server-fixed.js..."
    SERVER_FILE="server-fixed.js"
else
    echo "  Using server.js..."
    SERVER_FILE="server.js"
fi

# Start with nohup
nohup node "$SERVER_FILE" > orchestrator.log 2>&1 &
ORCH_PID=$!

echo "  Started with PID: $ORCH_PID"

# Wait for startup
echo -e "\n${YELLOW}Step 6: Waiting for service to start...${NC}"
for i in {1..10}; do
    sleep 1
    echo -n "."
    if curl -s http://127.0.0.1:$PORT/health >/dev/null 2>&1; then
        echo ""
        break
    fi
done

# Test the health endpoint
echo -e "\n${YELLOW}Step 7: Testing health endpoint...${NC}"
health_response=$(curl -s http://127.0.0.1:$PORT/health 2>/dev/null)

if [ -n "$health_response" ]; then
    echo "  Response: $health_response"
    
    if echo "$health_response" | grep -q "ok.*true"; then
        echo -e "  ${GREEN}✓ Orchestrator is running and healthy!${NC}"
    else
        echo -e "  ${YELLOW}⚠ Orchestrator responded but may not be fully healthy${NC}"
    fi
    
    # Show formatted response if jq is available
    if command -v jq >/dev/null 2>&1; then
        echo -e "\n${BLUE}Health Status:${NC}"
        echo "$health_response" | jq . 2>/dev/null || echo "$health_response"
    fi
else
    echo -e "  ${RED}✗ Orchestrator not responding${NC}"
    echo ""
    echo "Checking log for errors (last 20 lines):"
    tail -20 orchestrator.log
    echo ""
    echo "Possible issues:"
    echo "  1. Node.js not installed or wrong version"
    echo "  2. Missing dependencies (run: npm install)"
    echo "  3. Syntax error in server.js"
    echo "  4. Port still blocked by system"
fi

# Test auth endpoint
echo -e "\n${YELLOW}Step 8: Testing authenticated endpoint...${NC}"
probe_response=$(curl -s -X POST http://127.0.0.1:$PORT/convo/probe \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer 179e5120498d3fff1d744b8f4a3ab817" \
    -d '{"lang":"en"}' 2>/dev/null)

if echo "$probe_response" | grep -q "probe"; then
    echo -e "  ${GREEN}✓ Probe endpoint working with auth${NC}"
    echo "  Response: $probe_response"
else
    echo -e "  ${YELLOW}⚠ Probe endpoint not responding properly${NC}"
fi

echo -e "\n${GREEN}=========================================="
echo "ORCHESTRATOR RESTART COMPLETE"
echo "==========================================${NC}"
echo ""
echo "Service URL: http://127.0.0.1:$PORT"
echo "PID: $ORCH_PID"
echo "Log: $ORCH_DIR/orchestrator.log"
echo ""
echo "Monitor logs: tail -f orchestrator.log"
echo "Test system: bash test-system.sh"
echo ""

# Final check
if curl -s http://127.0.0.1:$PORT/health | grep -q "ok.*true" >/dev/null 2>&1; then
    echo -e "${GREEN}${BOLD}✓ ORCHESTRATOR IS RUNNING SUCCESSFULLY${NC}"
    exit 0
else
    echo -e "${YELLOW}⚠ Orchestrator may need additional configuration${NC}"
    echo "Check orchestrator.log for details"
    exit 1
fi
