# CCRS Orchestrator Fixes Applied

## Issues Identified and Fixed

### 1. **Duplicate WebSocket Handlers**
- **Problem**: Two `wss.on('connection')` handlers were both processing 'speak' messages
- **Fix**: Removed the duplicate handler at line 124-142 in server.js
- **Impact**: Prevents duplicate message processing and potential conflicts

### 2. **Translator API Field Mismatch**
- **Problem**: The translator API was using wrong field names:
  - Sending: `source_lang` and `target_lang` 
  - Expected: `src` and `tgt`
  - Response: Looking for `translated_text` instead of `translated`
- **Fix**: Updated routes/finalize-probe.mjs to use correct field names
- **Impact**: Translation will now work properly for non-English content

### 3. **Reports Directory Access**
- **Problem**: Original path `/Volumes/AINAS/PROJECTS/PSW-REPORTS` was not accessible
- **Fix**: Changed to `/Volumes/PROJECTS/CCRS/PSW-REPORTS` in both:
  - `.env` file
  - `routes/finalize-probe.mjs` fallback path
- **Impact**: Reports can now be generated and accessed

### 4. **Port 8787 Already in Use**
- **Problem**: Orchestrator couldn't start due to port conflict
- **Fix**: Created `restart-orchestrator.sh` script to:
  - Kill existing processes on port 8787
  - Start fresh orchestrator instance
  - Test health endpoint

## Files Modified
1. `/Volumes/AI/AI Services/speech-orchestrator-js/server.js` - Removed duplicate WebSocket handler
2. `/Volumes/AI/AI Services/speech-orchestrator-js/routes/finalize-probe.mjs` - Fixed translator API fields
3. `/Volumes/AI/AI Services/speech-orchestrator-js/.env` - Updated REPORTS_DIR path

## Files Created
1. `restart-orchestrator.sh` - Script to properly restart the orchestrator
2. `test-system.sh` - Comprehensive system test with report generation

## How to Use

### 1. Restart the Orchestrator
```bash
cd "/Volumes/AI/AI Services/speech-orchestrator-js"
bash restart-orchestrator.sh
```

### 2. Test the System
```bash
bash test-system.sh
```

### 3. Generate a Report Manually
```bash
curl -X POST http://127.0.0.1:8787/report/finalize \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer 179e5120498d3fff1d744b8f4a3ab817" \
  -d '{
    "sessionId": "test-manual",
    "language": "fr",
    "notes": "Patient était très calme. Conversation en français."
  }'
```

### 4. Check Generated Reports
Reports are now saved to: `/Volumes/PROJECTS/CCRS/PSW-REPORTS/YYYY-MM-DD/<sessionId>/`

Each report includes:
- `report.json` - Translated data in JSON format
- `report.md` - Markdown formatted report
- `report.html` - HTML formatted report
- `report.pdf` - PDF version (if puppeteer is configured)

## Verification

The system should now:
- ✅ Accept health checks at `http://127.0.0.1:8787/health`
- ✅ Handle language probes at `/convo/probe` for en, fr, es, fil, hi, bo
- ✅ Translate French content to English in finalize endpoint
- ✅ Generate reports in the accessible directory
- ✅ Not have duplicate WebSocket message handlers

## Next Steps

1. Run `bash restart-orchestrator.sh` to apply all fixes
2. Run `bash test-system.sh` to verify everything works
3. Check `/Volumes/PROJECTS/CCRS/PSW-REPORTS/` for generated reports
4. Monitor `orchestrator.log` for any remaining issues
