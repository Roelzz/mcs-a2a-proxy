# MCS Proxy A2A Server

A simple A2A (Agent-to-Agent) proxy server that forwards requests to Microsoft Copilot Studio agents using the Direct-to-Engine API.

## What It Does

```
External A2A Agent → This Proxy (A2A Server) → Copilot Studio Agent (via SDK)
```

This proxy allows external A2A-compliant agents to communicate with Microsoft Copilot Studio agents by:
1. Receiving A2A protocol requests
2. Authenticating users via Azure AD
3. Exchanging tokens using On-Behalf-Of (OBO) flow
4. Forwarding messages to Copilot Studio using the Direct-to-Engine API
5. Returning responses in A2A protocol format

## Features

- ✅ A2A protocol implementation (message/send endpoint)
- ✅ Azure AD authentication with JWT validation
- ✅ On-Behalf-Of (OBO) token exchange for Copilot Studio API
- ✅ In-memory conversation state management
- ✅ Request/response logging for debugging
- ✅ Health check endpoint
- ✅ Support for no-auth mode (local testing only)

## Prerequisites

- Python 3.11 or higher
- [uv](https://github.com/astral-sh/uv) package manager
- Azure AD app registration with appropriate permissions
- Microsoft Copilot Studio agent (published)

## Quick Start

### 1. Install uv (if not already installed)

```bash
# macOS/Linux
curl -LsSf https://astral.sh/uv/install.sh | sh

# Windows
powershell -c "irm https://astral.sh/uv/install.ps1 | iex"
```

### 2. Clone or Download This Project

```bash
cd mcs_proxy_a2a_server
```

### 3. Install Dependencies

```bash
uv sync
```

This will:
- Create a virtual environment
- Install all required packages
- Lock dependencies

### 4. Configure Environment Variables

Copy the example configuration:

```bash
cp .env.example .env
```

Edit `.env` with your actual values:

```env
# Azure AD / Entra ID
AZURE_AD_TENANT_ID=your-tenant-id-here
AZURE_AD_CLIENT_ID=your-app-client-id-here
AZURE_AD_CLIENT_SECRET=your-app-client-secret-here
AZURE_AD_AUDIENCE=api://your-client-id/access_mcs_proxy

# Copilot Studio
COPILOT_ENVIRONMENT_ID=your-environment-id-here
COPILOT_AGENT_IDENTIFIER=your-agent-schema-name-here

# Server Configuration
PORT=2009
LOG_LEVEL=INFO
BASE_URL=http://localhost:2009

# Authentication Mode
AUTH_MODE=microsoft  # or "no-auth" for testing
```

### 5. Run the Server

```bash
uv run python proxy.py
```

Or using uvicorn directly:

```bash
uv run uvicorn proxy:app --reload --port 2009
```

The server will start on `http://localhost:2009`.

## Understanding the Architecture

### Why Do You Need a Client Secret?

The **client secret is required for the On-Behalf-Of (OBO) token exchange**. Here's why:

**The Problem:**
- External A2A clients give you a token scoped to **your proxy** (`api://{your-client-id}/A2A.Invoke`)
- Copilot Studio requires a token scoped to **Power Platform API** (`https://api.powerplatform.com/CopilotStudio.Copilots.Invoke`)
- You can't just use the incoming token - wrong scope!

**The Solution: On-Behalf-Of (OBO) Flow:**
```
User Token (for proxy) → [OBO Exchange] → MCS Token (for Copilot Studio)
                           ↑
                    Client Secret proves
                    proxy's identity
```

When your proxy receives a user's token, it needs to **exchange** it for a Copilot Studio token. To do this exchange, the proxy must prove its own identity to Azure AD - that's what the client secret does.

**Alternative:** You can use a certificate instead of a client secret for better security in production.

## Azure AD App Registration Setup

To use this proxy with authentication, you need to set up an Azure AD app registration:

### 1. Create App Registration

1. Go to [Azure Portal](https://portal.azure.com)
2. Navigate to **Azure Active Directory** → **App registrations** → **New registration**
3. Name: "MCS A2A Proxy" (or any name)
4. Supported account types: Choose based on your needs (typically "Single tenant")
5. Redirect URI: Leave empty for now
6. Click **Register**

### 2. Configure API Permissions

#### Option A: Using the Portal (if the API appears)

1. Go to **API permissions** → **Add a permission**
2. Select **APIs my organization uses**
3. Search for **Power Platform API** or paste the App ID: `8578e004-a5c6-46e7-913e-12f58912df43`
4. Select **Delegated permissions**
5. Check `CopilotStudio.Copilots.Invoke`
6. Click **Add permissions**
7. Click **Grant admin consent** (if you're an admin)

#### Option B: If You Can't Find "Power Platform API"

The Power Platform API service principal might not be visible in your tenant yet. Here's how to fix it:

**On Mac/Linux:**
```bash
# Install Azure CLI if you don't have it
brew install azure-cli

# Login to Azure
az login

# Check if the service principal exists
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43

# If it doesn't exist, create it (if you get "already exists" error, that's fine!)
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43
```

**After running the command:**
- If you see "cannot be created... already in use" → **Good!** It already exists.
- Go back to Azure Portal and refresh the page
- Try searching for "Power Platform" or paste the GUID `8578e004-a5c6-46e7-913e-12f58912df43`

**Government Cloud Note:**
If you're in a **government cloud tenant** (GCC, GCC High, DoD), the error message might reference `api.gov.powerplatform.microsoft.us`. The permission name and App ID are the same, but the display name might be slightly different in the portal.

#### Option C: Manual Permission via Manifest (if all else fails)

1. In your app registration, go to **Manifest**
2. Find the `requiredResourceAccess` array
3. Add this entry:
```json
{
  "resourceAppId": "8578e004-a5c6-46e7-913e-12f58912df43",
  "resourceAccess": [
    {
      "id": "8c25b2b4-5b4f-4a73-b56a-5b84c2a094ad",
      "type": "Scope"
    }
  ]
}
```
4. Click **Save**
5. Go back to **API permissions** and click **Grant admin consent**

**Note:** The permission ID `8c25b2b4-5b4f-4a73-b56a-5b84c2a094ad` is the GUID for `CopilotStudio.Copilots.Invoke`.

### 3. Create Client Secret

1. Go to **Certificates & secrets** → **Client secrets** → **New client secret**
2. Description: "MCS Proxy Secret"
3. Expires: Choose duration (e.g., 24 months)
4. Click **Add**
5. **IMPORTANT**: Copy the secret value immediately (you won't be able to see it again)

### 4. Expose an API (for A2A clients)

1. Go to **Expose an API** → **Add a scope**
2. Accept the default Application ID URI: `api://{your-client-id}`
3. **Scope name:** `access_mcs_proxy`
4. **Who can consent:** **Admins and users** (or **Admins only** for tighter control)
5. **Admin consent display name:** `Access MCS A2A Proxy`
6. **Admin consent description:** `Allows the app to send messages to Microsoft Copilot Studio through the A2A proxy on behalf of the signed-in user`
7. **User consent display name:** `Access MCS A2A Proxy`
8. **User consent description:** `Allows you to send messages to Microsoft Copilot Studio through the A2A proxy`
9. **State:** **Enabled**
10. Click **Add scope**

**Important:** Copy the full scope URI that's generated. It will look like:
```
api://{your-client-id}/access_mcs_proxy
```

You'll need this for your `.env` file (see next step).

### 5. Get Configuration Values

Add these to your `.env` file:

- **AZURE_AD_TENANT_ID**: Azure AD → Overview → Tenant ID
- **AZURE_AD_CLIENT_ID**: App registration → Overview → Application (client) ID
- **AZURE_AD_CLIENT_SECRET**: The value you copied in step 3
- **AZURE_AD_AUDIENCE**: The full scope URI from step 4 (e.g., `api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca/access_mcs_proxy`)
- **COPILOT_ENVIRONMENT_ID**: Power Platform Admin Center → Environments → Your environment → Copy GUID from URL
- **COPILOT_AGENT_IDENTIFIER**: Copilot Studio → Your agent → Settings → Schema name

**Example .env:**
```env
AZURE_AD_TENANT_ID=12345678-1234-1234-1234-123456789abc
AZURE_AD_CLIENT_ID=1e5ee70f-eb2f-42c7-ab71-3874b43a02ca
AZURE_AD_CLIENT_SECRET=your-secret-value-here
AZURE_AD_AUDIENCE=api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca/access_mcs_proxy
COPILOT_ENVIRONMENT_ID=abcdef12-3456-7890-abcd-ef1234567890
COPILOT_AGENT_IDENTIFIER=cr123_myagent
PORT=2009
AUTH_MODE=microsoft
```

## Testing

### 1. Health Check

```bash
curl http://localhost:2009/health
```

Expected response:
```json
{
  "status": "healthy",
  "service": "mcs-proxy-agent",
  "version": "1.0.0",
  "auth_mode": "microsoft",
  "copilot_environment": "your-env-id",
  "copilot_agent": "your-agent-id"
}
```

### 2. Check Agent Card

```bash
curl http://localhost:2009/.well-known/agent.json
```

This returns the A2A agent card describing the proxy's capabilities.

### 3. Send a Test Message

**Important:** This proxy uses the **A2A protocol with JSON-RPC 2.0**, not REST endpoints.

The endpoint is the **root path** (`/`), and you send JSON-RPC requests:

```bash
curl -X POST http://localhost:2009/ \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "method": "message/send",
    "params": {
      "message": {
        "messageId": "msg-001",
        "role": "user",
        "parts": [{"text": "Hello, what can you help me with?"}]
      },
      "contextId": "test-context-123"
    },
    "id": 1
  }'
```

**With Authentication (AUTH_MODE=microsoft):**

First, get an access token:
```bash
# Get a token scoped to YOUR exposed API scope
az account get-access-token --resource api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca
```

Then add it to the request:
```bash
curl -X POST http://localhost:2009/ \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_TOKEN_HERE" \
  -d '{
    "jsonrpc": "2.0",
    "method": "message/send",
    "params": {
      "message": {
        "messageId": "msg-001",
        "role": "user",
        "parts": [{"text": "Hello, what can you help me with?"}]
      },
      "contextId": "test-context-123"
    },
    "id": 1
  }'
```

### 4. Testing Without Authentication (Local Only)

For local testing without setting up authentication for **A2A clients**:

1. Set `AUTH_MODE=no-auth` in your `.env` file
2. **Still configure Azure AD credentials** (the proxy needs them to call Copilot Studio)
3. Restart the server
4. Send requests without the Authorization header

**Important Notes:**
- `AUTH_MODE=no-auth` means **A2A clients don't need to authenticate to the proxy**
- The proxy **still needs Azure AD credentials** to call Copilot Studio
- The proxy will use **client credentials (app-only)** instead of user context
- This means **no user identity** is passed to Copilot Studio

**Example .env for no-auth testing:**
```env
AUTH_MODE=no-auth
AZURE_AD_TENANT_ID=your-tenant-id
AZURE_AD_CLIENT_ID=your-client-id
AZURE_AD_CLIENT_SECRET=your-client-secret
COPILOT_ENVIRONMENT_ID=your-env-id
COPILOT_AGENT_IDENTIFIER=your-agent-name
PORT=2009
```

**WARNING**: This mode should NEVER be used in production!

## Project Structure

```
mcs_proxy_a2a_server/
├── proxy.py              # Main application (single file)
├── pyproject.toml        # Dependencies managed by uv
├── .env                  # Local configuration (not in git)
├── .env.example          # Configuration template
└── README.md             # This file
```

## How It Works

### Request Flow

1. **A2A Request Arrives**: External agent sends A2A-formatted request
2. **Authentication**: Azure AD middleware validates JWT token
3. **Token Exchange (OBO)**: Proxy exchanges user token for Copilot Studio API token
4. **State Lookup**: Proxy checks if conversation exists for this context
5. **Forward to MCS**: Proxy calls Copilot Studio using Direct-to-Engine SDK
6. **Collect Response**: Proxy waits for MCS response (synchronous in Phase 1)
7. **Return A2A Task**: Proxy formats response as A2A Task (completed state)

### State Management

- **In-Memory Only**: Conversations are stored in a Python dict
- **Context → Conversation Mapping**: A2A `context_id` maps to MCS `conversation_id`
- **Restart = Lost State**: Restarting the server clears all conversations
- **Good for POC**: Simple, no external dependencies

### Logging

The proxy logs all requests and responses for debugging:
- Request method, URL, headers, body
- Response status, headers, body
- Authentication events
- Token exchange events
- MCS API calls

Set `LOG_LEVEL=DEBUG` in `.env` for more detailed logs.

## Limitations (POC Version)

This is a proof-of-concept with intentional limitations:

- ❌ **No streaming**: Waits for full MCS response before returning
- ❌ **In-memory state**: Restart = lost conversations
- ❌ **No rate limiting**: Can be overwhelmed with too many requests
- ❌ **No Redis**: No distributed state management
- ❌ **Basic error handling**: Logs errors but minimal retry logic
- ❌ **No metrics/observability**: Basic logging only

These are acceptable for a POC/MVP running locally with <10 concurrent users.

## Troubleshooting

### "Can't find Power Platform API in Azure Portal"

**Symptoms:** When trying to add API permissions, "Power Platform API" doesn't appear in the list.

**Cause:** The Power Platform API service principal isn't registered in your tenant yet.

**Solution:**
```bash
# Verify it exists (should show the display name)
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43 --query "displayName"

# If you get "already exists" error when trying to create, that's actually good!
# It means the service principal is there.
```

**Next steps:**
1. Try searching by the App ID directly: `8578e004-a5c6-46e7-913e-12f58912df43`
2. Check if you're in a government cloud tenant (the display name might be different)
3. Use **Option C: Manual Permission via Manifest** from the setup section above
4. After adding the permission, refresh the Azure Portal page

**Government Cloud tenants:** If you see errors mentioning `api.gov.powerplatform.microsoft.us`, you're in a government cloud. The permission name and ID are the same, but you might need to search by GUID instead of name.

### "No valid authentication found"

- Check that you're sending the Authorization header with a valid Bearer token
- Verify the token is scoped to **your exposed API scope** (e.g., `api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca/access_mcs_proxy`)
- Check that `AUTH_MODE=microsoft` in your `.env`
- Verify `AZURE_AD_AUDIENCE` in `.env` matches the scope you exposed in step 4

### "OBO failed"

- Verify `AZURE_AD_CLIENT_SECRET` is correct
- Check that the Power Platform API permission is granted
- Ensure admin consent was granted for the permission
- Verify the incoming token is valid and not expired

### "Failed to connect to Copilot Studio"

- Verify `COPILOT_ENVIRONMENT_ID` is correct (GUID format)
- Verify `COPILOT_AGENT_IDENTIFIER` is the schema name (not display name)
- Check that the agent is published in Copilot Studio
- Ensure the OBO token has the correct scope

### Server won't start

- Check that port 2009 is not already in use (or change `PORT` in `.env`)
- Verify all required environment variables are set
- Run `uv sync` to ensure dependencies are installed
- Check logs for detailed error messages

## Development

### Running in Development Mode

The proxy includes auto-reload for development:

```bash
uv run python proxy.py
```

Any changes to `proxy.py` will automatically restart the server.

### Adding Features

The proxy is a single file (`proxy.py`) for simplicity. To add features:

1. Find the relevant section (marked with comment headers)
2. Add your code
3. Test locally with `AUTH_MODE=no-auth`
4. Test with authentication before deploying

### Running Tests

Currently no automated tests (POC scope). Manual testing:

1. Test health endpoint
2. Test agent card endpoint
3. Test message/send with valid token
4. Test multi-turn conversations (same contextId)

## Next Steps (Beyond POC)

If this POC is successful and you need production deployment:

1. **Add Redis**: For distributed state management
2. **Add Streaming**: Stream MCS responses back to caller
3. **Add Rate Limiting**: Prevent abuse
4. **Add Proper Error Handling**: Retry logic, circuit breakers
5. **Add Metrics**: Prometheus/OpenTelemetry
6. **Refactor Structure**: Split into multiple files/modules
7. **Add Tests**: Unit and integration tests
8. **Deploy to Azure**: App Service or Container Apps

## License

This is a proof-of-concept implementation. Adapt as needed for your use case.

## Support

For issues or questions:
1. Check the troubleshooting section above
2. Review logs (set `LOG_LEVEL=DEBUG`)
3. Verify Azure AD and Copilot Studio configuration

## References

- [A2A Protocol Specification](https://a2a-protocol.org/latest/specification/)
- [Microsoft Agents SDK](https://github.com/microsoft/Agents)
- [Copilot Studio Direct-to-Engine](https://learn.microsoft.com/en-us/microsoft-copilot-studio/publication-integrate-web-or-native-app-m365-agents-sdk)
- [Azure AD On-Behalf-Of Flow](https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-on-behalf-of-flow)
