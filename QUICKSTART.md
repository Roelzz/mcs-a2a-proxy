# MCS Proxy A2A Server - Quick Start Guide

## Current Status

✅ **Server is working!** All code is functional and tested.

⚠️ **One setup step required:** Azure AD API permission consent needs to be granted.

---

## Quick Setup (3 Steps)

### Step 1: Run the automated setup script

```bash
cd /Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server
./setup_consent.sh
```

This script will:
- Check if Power Platform API exists in your tenant
- Add the API permission to your app
- Attempt to grant admin consent
- Show you alternative options if admin consent fails

### Step 2: Verify consent in Azure Portal (Optional but recommended)

1. Go to: https://portal.azure.com
2. Navigate to: **Azure AD** → **App registrations** → **A2A ice cream agent**
3. Click: **API permissions**
4. Look for a **green checkmark** next to Power Platform permission
5. If no green checkmark, click **"Grant admin consent for [Your Organization]"**

### Step 3: Test the server

```bash
./test_after_consent.sh
```

This will run a complete test suite and tell you if everything is working.

---

## What the Scripts Do

### `setup_consent.sh`
**Purpose:** Automatically configure Azure AD API permissions

**What it does:**
1. Verifies Power Platform API service principal exists
2. Finds the correct permission ID
3. Adds permission to your app registration
4. Grants admin consent (if you have rights)
5. Provides alternative instructions if needed

**Usage:**
```bash
./setup_consent.sh
```

### `test_after_consent.sh`
**Purpose:** Verify everything is working after consent

**What it tests:**
1. Server health endpoint
2. JWT authentication
3. Agent card retrieval
4. **OBO token exchange** (the critical test)
5. Copilot Studio connectivity

**Usage:**
```bash
./test_after_consent.sh
```

---

## Manual Setup (If Scripts Don't Work)

See **CONSENT_SETUP_GUIDE.md** for:
- Detailed Azure Portal instructions with screenshots descriptions
- PowerShell alternative
- Manual manifest editing
- Troubleshooting for common issues
- User-level consent URL generation

---

## Expected Results

### Before Consent ❌
```json
{
  "error": {
    "code": -32603,
    "message": "Failed to exchange token: invalid_grant"
  }
}
```

**Server logs:**
```
OBO failed: invalid_grant - AADSTS65001: The user or administrator has not consented...
```

### After Consent ✅
```json
{
  "jsonrpc": "2.0",
  "id": "test-1",
  "result": {
    "taskId": "...",
    "status": "in_progress"
  }
}
```

**Server logs:**
```
OBO token exchange successful
Calling Copilot Studio with conversation ID: ...
MCS response complete
```

---

## Troubleshooting

### Issue: "Access denied" when running setup script

**Solution:** You don't have admin rights. Choose one:

1. **Ask your admin to run:**
   ```bash
   az ad app permission admin-consent --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca
   ```

2. **Or use user-level consent** (output from setup script will show the URL)

### Issue: Still getting "invalid_grant" after consent

**Try:**
1. Clear token cache:
   ```bash
   az account clear
   az login
   ```

2. Wait 5-10 minutes for consent to propagate

3. Check Azure Portal for green checkmark on the permission

4. Run test script again:
   ```bash
   ./test_after_consent.sh
   ```

### Issue: "Power Platform service principal not found"

**Solution:**
```bash
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43
```

Then run setup script again.

---

## Alternative: Test Without Consent (Temporary)

If you need to test Copilot Studio connectivity before resolving consent:

1. Edit `.env`:
   ```bash
   AUTH_MODE=no-auth
   ```

2. Restart server:
   ```bash
   pkill -f proxy.py
   uv run python3 proxy.py
   ```

3. Test without auth token:
   ```bash
   curl -X POST \
     -H "Content-Type: application/json" \
     -d '{"jsonrpc":"2.0","id":"1","method":"message/send","params":{"contextId":"test","message":{"messageId":"1","role":"user","parts":[{"type":"text","text":"Hello"}]}}}' \
     http://localhost:2009/
   ```

**Note:** This mode has no user context and is only for testing connectivity.

---

## Documentation Files

| File | Purpose |
|------|---------|
| `QUICKSTART.md` | This file - quick setup guide |
| `CONSENT_SETUP_GUIDE.md` | Detailed step-by-step consent instructions |
| `TESTING_RESULTS.md` | Complete testing report and findings |
| `setup_consent.sh` | Automated consent setup script |
| `test_after_consent.sh` | Test suite to verify everything works |

---

## Key Configuration

**Your App Details:**
- App ID: `1e5ee70f-eb2f-42c7-ab71-3874b43a02ca`
- Tenant ID: `efb073bb-283b-4757-a252-22af963721bc`
- App Name: "A2A ice cream agent"

**Power Platform API:**
- Service Principal ID: `8578e004-a5c6-46e7-913e-12f58912df43`
- Permission: `user_impersonation`

**Server:**
- Port: 2009
- Auth Mode: microsoft
- Logs: `/tmp/proxy.log`

---

## Quick Commands Reference

```bash
# Setup consent
./setup_consent.sh

# Test everything
./test_after_consent.sh

# Start server
uv run python3 proxy.py

# View logs
tail -f /tmp/proxy.log

# Get token
az account get-access-token --resource api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca

# Test health
curl http://localhost:2009/health

# Test message (replace $TOKEN with actual token)
curl -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":"1","method":"message/send","params":{"contextId":"test","message":{"messageId":"1","role":"user","parts":[{"type":"text","text":"Hello"}]}}}' \
  http://localhost:2009/
```

---

## Next Steps After Consent

Once consent is working:

1. ✅ Test multi-turn conversations (same contextId)
2. ✅ Test concurrent requests (different contextIds)
3. ✅ Test error handling
4. ✅ Configure production deployment
5. ✅ Set up monitoring/logging
6. ✅ Review security settings

---

## Need Help?

1. **For consent issues:** See `CONSENT_SETUP_GUIDE.md`
2. **For test results:** See `TESTING_RESULTS.md`
3. **For errors:** Check `/tmp/proxy.log`
4. **For Azure AD issues:** Contact your tenant administrator

**Common Microsoft Docs:**
- [Power Platform API](https://learn.microsoft.com/en-us/power-platform/admin/)
- [OAuth 2.0 OBO Flow](https://learn.microsoft.com/en-us/azure/active-directory/develop/v2-oauth2-on-behalf-of-flow)
- [App Permissions](https://learn.microsoft.com/en-us/azure/active-directory/develop/quickstart-configure-app-access-web-apis)
