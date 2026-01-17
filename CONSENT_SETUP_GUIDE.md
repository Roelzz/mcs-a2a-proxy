# Azure AD API Permission Consent - Setup Guide

## Overview
This guide provides detailed steps to grant the necessary API permissions for the MCS Proxy A2A Server to perform On-Behalf-Of (OBO) token exchange with Power Platform APIs.

**Error Being Fixed:**
```
AADSTS65001: The user or administrator has not consented to use the application
with ID '1e5ee70f-eb2f-42c7-ab71-3874b43a02ca'
```

---

## Prerequisites

- Azure AD tenant admin rights OR ability to grant consent for your user
- Access to Azure Portal (portal.azure.com)
- Application ID: `1e5ee70f-eb2f-42c7-ab71-3874b43a02ca`
- Tenant ID: `efb073bb-283b-4757-a252-22af963721bc`

---

## Method 1: Azure Portal (Recommended)

### Step 1: Navigate to App Registration

1. Open your browser and go to: https://portal.azure.com
2. Sign in with your Azure AD credentials
3. In the search bar at the top, type **"App registrations"**
4. Click on **"App registrations"** in the results
5. You should see the app **"A2A ice cream agent"** in the list
   - If you don't see it, click **"All applications"** tab
6. Click on **"A2A ice cream agent"** to open it

**Direct link:**
https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/CallAnAPI/appId/1e5ee70f-eb2f-42c7-ab71-3874b43a02ca

### Step 2: Add Power Platform API Permission

1. In the left sidebar, click **"API permissions"**
2. You'll see the current permissions listed
3. Click the **"+ Add a permission"** button at the top
4. A panel will open on the right side

#### Option A: If Power Platform API is Available
1. In the "Request API permissions" panel, look for **"APIs my organization uses"** tab
2. In the search box, type: **"PowerApps-Advisor"** or **"Power Platform"** or **"Dynamics CRM"**
3. Click on the result that appears (usually called "Dynamics CRM" or similar)
4. Select **"Delegated permissions"**
5. Look for and check one of these permissions:
   - `user_impersonation` (most common)
   - `CopilotStudio.Copilots.Invoke`
   - Or any Copilot Studio related permission
6. Click **"Add permissions"** at the bottom

#### Option B: If Power Platform API is NOT Listed (Most Likely)
You need to add it by Service Principal ID first:

1. Close the "Request API permissions" panel if open
2. We'll use Azure CLI or PowerShell to add it (see steps below)

---

## Method 2: Azure CLI (Easiest Method)

### Step 1: Ensure Power Platform Service Principal Exists

```bash
# Check if Power Platform API service principal exists in your tenant
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43

# If you get an error "not found", create it:
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43
```

**Expected output:**
```json
{
  "accountEnabled": true,
  "appDisplayName": "PowerApps-Advisor",
  "appId": "8578e004-a5c6-46e7-913e-12f58912df43",
  "appOwnerOrganizationId": "...",
  "servicePrincipalType": "Application"
}
```

### Step 2: Get the OAuth2 Permission ID

```bash
# Get the user_impersonation permission scope ID
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43 --query "oauth2PermissionScopes[?value=='user_impersonation'].id" -o tsv
```

**Note the permission ID that's returned** (it will be a GUID like `e2cea78f-e743-4d8f-8546-7a4d1f6e2b5d`)

### Step 3: Add API Permission to Your App

```bash
# Add the permission (replace <PERMISSION_ID> with the ID from Step 2)
az ad app permission add \
  --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca \
  --api 8578e004-a5c6-46e7-913e-12f58912df43 \
  --api-permissions <PERMISSION_ID>=Scope
```

**Example with common permission ID:**
```bash
az ad app permission add \
  --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca \
  --api 8578e004-a5c6-46e7-913e-12f58912df43 \
  --api-permissions e2cea78f-e743-4d8f-8546-7a4d1f6e2b5d=Scope
```

### Step 4: Grant Admin Consent

```bash
# Grant admin consent for all users (requires admin rights)
az ad app permission admin-consent \
  --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca
```

**Expected output:**
```
Consent granted successfully.
```

---

## Method 3: PowerShell with Microsoft.Graph Module

### Step 1: Install and Connect

```powershell
# Install Microsoft.Graph module (if not already installed)
Install-Module Microsoft.Graph -Scope CurrentUser

# Connect to Microsoft Graph
Connect-MgGraph -Scopes "Application.ReadWrite.All", "AppRoleAssignment.ReadWrite.All"
```

### Step 2: Add API Permission

```powershell
# Variables
$appId = "1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"
$resourceAppId = "8578e004-a5c6-46e7-913e-12f58912df43"  # Power Platform API

# Get your app
$app = Get-MgApplication -Filter "appId eq '$appId'"

# Get Power Platform service principal
$resourceSp = Get-MgServicePrincipal -Filter "appId eq '$resourceAppId'"

# Get the permission scope (user_impersonation)
$permission = $resourceSp.Oauth2PermissionScopes | Where-Object { $_.Value -eq "user_impersonation" }

# Add the permission
$requiredResourceAccess = @{
    ResourceAppId = $resourceAppId
    ResourceAccess = @(
        @{
            Id = $permission.Id
            Type = "Scope"
        }
    )
}

Update-MgApplication -ApplicationId $app.Id -RequiredResourceAccess @($requiredResourceAccess)

Write-Host "Permission added successfully!"
```

### Step 3: Grant Admin Consent

```powershell
# Get your app's service principal
$appSp = Get-MgServicePrincipal -Filter "appId eq '$appId'"

# Grant admin consent
New-MgOauth2PermissionGrant -ClientId $appSp.Id -ConsentType "AllPrincipals" -ResourceId $resourceSp.Id -Scope "user_impersonation"

Write-Host "Admin consent granted!"
```

---

## Method 4: Manual API Permission Configuration in Portal

If the automated methods don't work, you can manually configure the permission using the app manifest:

### Step 1: Open App Manifest

1. Go to Azure Portal → App registrations
2. Click on **"A2A ice cream agent"**
3. In the left sidebar, click **"Manifest"**

### Step 2: Edit Manifest

1. Find the `"requiredResourceAccess"` section (around line 50-70)
2. Add this entry to the array:

```json
{
  "resourceAppId": "8578e004-a5c6-46e7-913e-12f58912df43",
  "resourceAccess": [
    {
      "id": "e2cea78f-e743-4d8f-8546-7a4d1f6e2b5d",
      "type": "Scope"
    }
  ]
}
```

**Complete example:**
```json
"requiredResourceAccess": [
  {
    "resourceAppId": "00000003-0000-0000-c000-000000000000",
    "resourceAccess": [
      {
        "id": "e1fe6dd8-ba31-4d61-89e7-88639da4683d",
        "type": "Scope"
      }
    ]
  },
  {
    "resourceAppId": "8578e004-a5c6-46e7-913e-12f58912df43",
    "resourceAccess": [
      {
        "id": "e2cea78f-e743-4d8f-8546-7a4d1f6e2b5d",
        "type": "Scope"
      }
    ]
  }
],
```

3. Click **"Save"** at the top

### Step 3: Grant Consent in Portal

1. Go back to **"API permissions"** in the left sidebar
2. You should now see the Power Platform permission listed
3. Click **"Grant admin consent for [Your Organization]"**
4. Click **"Yes"** to confirm
5. Wait for the green checkmarks to appear in the "Status" column

---

## Verification Steps

### 1. Check Permission Status in Portal

1. Go to Azure Portal → App registrations → A2A ice cream agent
2. Click **"API permissions"**
3. Look for **"PowerApps-Advisor"** or **"Dynamics CRM"** in the list
4. The **"Status"** column should show **"Granted for [Your Org]"** with a green checkmark

### 2. Test with Azure CLI

```bash
# List all permissions for your app
az ad app permission list --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca
```

Look for an entry with `"resourceAppId": "8578e004-a5c6-46e7-913e-12f58912df43"`

### 3. Test the Proxy Server

```bash
# Get a fresh token
TOKEN=$(az account get-access-token --resource api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca | jq -r .accessToken)

# Test message send
curl -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "test-after-consent",
    "method": "message/send",
    "params": {
      "contextId": "test-consent",
      "message": {
        "messageId": "msg-1",
        "role": "user",
        "parts": [{"type": "text", "text": "Hello, are you working now?"}]
      }
    }
  }' \
  http://localhost:2009/
```

**Expected Result BEFORE Consent:**
```json
{
  "error": {
    "code": -32603,
    "message": "Failed to exchange token: invalid_grant"
  }
}
```

**Expected Result AFTER Consent:**
```json
{
  "jsonrpc": "2.0",
  "id": "test-after-consent",
  "result": {
    "taskId": "...",
    "status": "in_progress"
  }
}
```

### 4. Check Server Logs

```bash
# Monitor logs for successful OBO exchange
tail -f /tmp/proxy.log | grep -E "OBO token exchange successful|Calling Copilot Studio"
```

**You should see:**
```
OBO token exchange successful
Calling Copilot Studio with conversation ID: ...
```

---

## Troubleshooting

### Issue 1: "Access Denied" When Granting Consent

**Problem:** You don't have admin rights to grant consent for all users

**Solution 1 - User Consent Flow:**
Create a consent URL for individual users:

```bash
# Your app details
APP_ID="1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"
TENANT_ID="efb073bb-283b-4757-a252-22af963721bc"
REDIRECT_URI="https://testing.roelschenk.com"

# Consent URL
echo "https://login.microsoftonline.com/${TENANT_ID}/oauth2/v2.0/authorize?client_id=${APP_ID}&response_type=code&redirect_uri=${REDIRECT_URI}&response_mode=query&scope=https://api.powerplatform.com/user_impersonation"
```

1. Open the URL in a browser
2. Sign in with your Azure AD account
3. Accept the consent prompt
4. You'll be redirected (may show error, that's OK - consent is what matters)

**Solution 2 - Request Admin Consent:**
Ask your Azure AD administrator to grant consent using the methods above.

### Issue 2: Power Platform Service Principal Not Found

**Problem:** `az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43` returns not found

**Solution:**
```bash
# Create the service principal in your tenant
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43

# Verify it was created
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43
```

### Issue 3: Permission ID Not Found

**Problem:** Can't find the correct permission ID for user_impersonation

**Solution:**
```bash
# List all available permissions for Power Platform API
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43 --query "oauth2PermissionScopes[].{Value:value, Id:id}" -o table

# Use any permission that looks relevant to Copilot Studio or user impersonation
```

### Issue 4: Still Getting "invalid_grant" After Consent

**Possible causes:**

1. **Token Cache:** Get a fresh token
   ```bash
   az account clear
   az login
   TOKEN=$(az account get-access-token --resource api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca | jq -r .accessToken)
   ```

2. **Wrong Permission Scope:** The OBO flow might need a different scope
   - Try adding `https://api.powerplatform.com/.default` scope
   - Check with your Power Platform admin for the correct scope

3. **Client Secret Expired:** Verify your client secret is still valid
   ```bash
   # Check in Azure Portal → App registrations → Certificates & secrets
   # If expired, generate a new secret and update .env
   ```

4. **Tenant Configuration:** Some tenants have additional security policies
   - Check with your Azure AD admin about conditional access policies
   - Verify the app is not blocked by tenant-wide policies

---

## Alternative: Test Without OBO (No-Auth Mode)

If you need to test Copilot Studio connectivity before resolving consent:

### Step 1: Switch to No-Auth Mode

```bash
# Edit .env file
nano /Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server/.env
```

Change:
```bash
AUTH_MODE=microsoft
```

To:
```bash
AUTH_MODE=no-auth
```

### Step 2: Restart Server

```bash
# Stop current server
pkill -f "proxy.py"

# Start in no-auth mode
cd /Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server
uv run python3 proxy.py
```

### Step 3: Test Without Token

```bash
# No Authorization header needed in no-auth mode
curl -X POST \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "no-auth-test",
    "method": "message/send",
    "params": {
      "contextId": "test-no-auth",
      "message": {
        "messageId": "msg-1",
        "role": "user",
        "parts": [{"type": "text", "text": "Hello"}]
      }
    }
  }' \
  http://localhost:2009/
```

**Note:** This mode uses client credentials (no user context) and should only be used for testing.

---

## Summary Checklist

- [ ] Power Platform service principal exists in tenant
- [ ] API permission added to app registration
- [ ] Admin consent granted (green checkmark in portal)
- [ ] Fresh token obtained after consent
- [ ] Server restarted (if needed)
- [ ] Test request succeeds
- [ ] Logs show "OBO token exchange successful"
- [ ] Copilot Studio responds with agent messages

---

## Quick Reference

**Key GUIDs:**
- Your App ID: `1e5ee70f-eb2f-42c7-ab71-3874b43a02ca`
- Tenant ID: `efb073bb-283b-4757-a252-22af963721bc`
- Power Platform API: `8578e004-a5c6-46e7-913e-12f58912df43`

**Quick Commands:**
```bash
# Check service principal
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43

# Create if missing
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43

# Add permission (replace <ID> with actual permission ID)
az ad app permission add \
  --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca \
  --api 8578e004-a5c6-46e7-913e-12f58912df43 \
  --api-permissions <ID>=Scope

# Grant consent
az ad app permission admin-consent --id 1e5ee70f-eb2f-42c7-ab71-3874b43a02ca

# Test
TOKEN=$(az account get-access-token --resource api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca | jq -r .accessToken)
curl -H "Authorization: Bearer $TOKEN" http://localhost:2009/.well-known/agent.json
```

---

## Need Help?

If you encounter issues not covered here:
1. Check the server logs: `tail -f /tmp/proxy.log`
2. Review Azure AD sign-in logs in Azure Portal
3. Contact your Azure AD administrator for tenant-specific policies
4. Check Microsoft documentation for Power Platform API permissions

**Common Microsoft Docs:**
- Power Platform API: https://learn.microsoft.com/en-us/power-platform/admin/
- OBO Flow: https://learn.microsoft.com/en-us/azure/active-directory/develop/v2-oauth2-on-behalf-of-flow
- App Permissions: https://learn.microsoft.com/en-us/azure/active-directory/develop/quickstart-configure-app-access-web-apis
