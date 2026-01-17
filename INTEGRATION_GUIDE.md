# MCS Proxy A2A Server - Integration Guide

## Overview

This guide teaches you how to integrate with the MCS Proxy A2A Server, understand the A2A protocol, and learn the On-Behalf-Of (OBO) authentication pattern.

**Target Audience:**
- Developers learning A2A protocol
- Teams integrating with the proxy
- Anyone wanting to understand OBO authentication
- Students/researchers studying authentication patterns

---

## Table of Contents

1. [Understanding the Architecture](#understanding-the-architecture)
2. [Authentication Flow](#authentication-flow)
3. [API Reference](#api-reference)
4. [Client Examples](#client-examples)
5. [Common Patterns](#common-patterns)
6. [Troubleshooting](#troubleshooting)

---

## Understanding the Architecture

### System Components

```
┌─────────────┐         ┌──────────────┐         ┌──────────────────┐
│             │  HTTP   │              │  OBO    │                  │
│  A2A Client ├────────►│  MCS Proxy   ├────────►│  Azure AD        │
│             │  +JWT   │  (This app)  │ Token   │                  │
└─────────────┘         └──────┬───────┘ Exchange└──────────────────┘
                               │
                               │ HTTP + MCS Token
                               ▼
                        ┌──────────────────┐
                        │ Copilot Studio   │
                        │ Agent            │
                        └──────────────────┘
```

### Request Flow

1. **Client → Proxy:** A2A request with JWT token
2. **Proxy → Azure AD:** Exchange user JWT for MCS token (OBO)
3. **Proxy → Copilot Studio:** Forward request with MCS token
4. **Copilot Studio → Proxy:** Agent response
5. **Proxy → Client:** A2A formatted response

### Why a Proxy?

**Problem:** Copilot Studio uses Microsoft's Direct-to-Engine API, but many clients want standard A2A protocol
**Solution:** This proxy translates between A2A protocol and Copilot Studio API

**Benefits:**
- Standard A2A interface for clients
- Handles token exchange complexity
- Manages conversation state
- Provides consistent API regardless of backend changes

---

## Authentication Flow

### Understanding OBO (On-Behalf-Of)

**What is OBO?**
The On-Behalf-Of flow allows a service to call another service using the identity of the original user.

**Detailed Flow:**

```
Step 1: User authenticates
┌──────────┐
│ User     │ ──login──► Azure AD
└──────────┘            │
                        ▼
                    User JWT Token
                    (audience: proxy)

Step 2: User calls proxy
┌──────────┐
│ Client   │ ──HTTP + User JWT──► Proxy
└──────────┘

Step 3: Proxy exchanges token
┌──────────┐
│ Proxy    │ ──User JWT + Client Secret──► Azure AD
└──────────┘                                 │
                                             ▼
                                         MCS Token
                                         (audience: Copilot Studio)

Step 4: Proxy calls Copilot Studio
┌──────────┐
│ Proxy    │ ──HTTP + MCS Token──► Copilot Studio
└──────────┘                          │
                                      ▼
                                  Agent Response
```

### Key Concepts

**1. JWT Token (User → Proxy)**
```json
{
  "aud": "api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca",
  "iss": "https://sts.windows.net/{tenant}/",
  "name": "Roel Schenk",
  "oid": "6173da01-d84e-4dbd-beef-12fadce152f1",
  "scp": "access_as_user"
}
```

**2. MCS Token (Proxy → Copilot Studio)**
```json
{
  "aud": "https://api.powerplatform.com/",
  "iss": "https://sts.windows.net/{tenant}/",
  "name": "Roel Schenk",
  "oid": "6173da01-d84e-4dbd-beef-12fadce152f1"
}
```

**Key Point:** The user identity (`name`, `oid`) is preserved across token exchange!

---

## API Reference

### Base URL

```
Local: http://localhost:2009
Production: https://your-domain.com
```

### Endpoints

#### 1. Health Check

**No authentication required**

```http
GET /health

Response 200 OK
{
  "status": "healthy",
  "service": "mcs-proxy-agent",
  "version": "1.0.0",
  "auth_mode": "microsoft",
  "copilot_environment": "04e42287-82ad-e3a8-98c9-5966dda5b101",
  "copilot_agent": "copilots_header_crf88_rrs_a2a_test"
}
```

#### 2. Agent Card

**Authentication required**

```http
GET /.well-known/agent.json
Authorization: Bearer {jwt_token}

Response 200 OK
{
  "name": "MCS Proxy Agent",
  "description": "A2A proxy server that forwards requests to Microsoft Copilot Studio agents",
  "version": "1.0.0",
  "url": "https://testing.roelschenk.com",
  "protocolVersion": "0.3.0",
  "preferredTransport": "JSONRPC",
  "capabilities": {
    "streaming": false,
    "pushNotifications": false
  },
  "defaultInputModes": ["text"],
  "defaultOutputModes": ["text"],
  "skills": [
    {
      "id": "mcs-proxy",
      "name": "Copilot Studio Proxy",
      "description": "Proxy requests to Microsoft Copilot Studio agents",
      "tags": ["copilot-studio", "proxy", "mcs"],
      "examples": [
        "Forward my message to Copilot Studio",
        "Ask the MCS agent a question"
      ]
    }
  ]
}
```

#### 3. Send Message (Main Endpoint)

**Authentication required**

```http
POST /
Authorization: Bearer {jwt_token}
Content-Type: application/json

Request Body (JSON-RPC 2.0):
{
  "jsonrpc": "2.0",
  "id": "unique-request-id",
  "method": "message/send",
  "params": {
    "contextId": "conversation-identifier",
    "message": {
      "messageId": "unique-message-id",
      "role": "user",
      "parts": [
        {
          "type": "text",
          "text": "Your message here"
        }
      ]
    }
  }
}

Response 200 OK:
{
  "jsonrpc": "2.0",
  "id": "unique-request-id",
  "result": {
    "id": "task-id",
    "kind": "task",
    "status": {
      "state": "completed",
      "message": {
        "messageId": "response-msg-id",
        "role": "agent",
        "parts": [
          {
            "kind": "text",
            "text": "Agent response here"
          }
        ],
        "contextId": "conversation-identifier",
        "taskId": "task-id"
      }
    },
    "contextId": "conversation-identifier",
    "history": [
      {
        "messageId": "unique-message-id",
        "role": "user",
        "parts": [{"kind": "text", "text": "Your message here"}],
        "contextId": "conversation-identifier",
        "taskId": "task-id"
      },
      {
        "messageId": "response-msg-id",
        "role": "agent",
        "parts": [{"kind": "text", "text": "Agent response here"}],
        "contextId": "conversation-identifier",
        "taskId": "task-id"
      }
    ]
  }
}

Error Response:
{
  "jsonrpc": "2.0",
  "id": "unique-request-id",
  "error": {
    "code": -32603,
    "message": "Error description"
  }
}
```

### Request Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| contextId | string | Yes | Unique identifier for the conversation. Same ID = same conversation. |
| messageId | string | Yes | Unique identifier for this specific message. |
| role | string | Yes | Must be "user" for client messages. |
| parts | array | Yes | Array of message parts (text, images, etc.). |
| type | string | Yes | Part type. Currently only "text" supported. |
| text | string | Yes | The actual message text. |

### Error Codes

| Code | Meaning |
|------|---------|
| -32600 | Invalid Request |
| -32601 | Method Not Found |
| -32602 | Invalid Parameters |
| -32603 | Internal Error |
| 401 | Unauthorized (invalid/missing JWT) |

---

## Client Examples

### Example 1: Bash/cURL

```bash
#!/bin/bash

# Configuration
PROXY_URL="http://localhost:2009"
APP_ID="1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"

# Get token
TOKEN=$(az account get-access-token --resource "api://${APP_ID}" | jq -r .accessToken)

# Send message
curl -X POST "${PROXY_URL}/" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "msg-'$(date +%s)'",
    "method": "message/send",
    "params": {
      "contextId": "my-conversation",
      "message": {
        "messageId": "msg-'$(date +%s)'",
        "role": "user",
        "parts": [
          {
            "type": "text",
            "text": "Hello, how can you help me?"
          }
        ]
      }
    }
  }'
```

### Example 2: Python

```python
import requests
import json
import subprocess
from datetime import datetime

class MCSproxyClient:
    def __init__(self, proxy_url, app_id):
        self.proxy_url = proxy_url
        self.app_id = app_id
        self.token = None
        self.context_id = f"python-client-{datetime.now().timestamp()}"

    def get_token(self):
        """Get Azure AD token using Azure CLI"""
        result = subprocess.run(
            ["az", "account", "get-access-token",
             "--resource", f"api://{self.app_id}"],
            capture_output=True,
            text=True
        )
        token_data = json.loads(result.stdout)
        self.token = token_data['accessToken']
        return self.token

    def send_message(self, text):
        """Send a message to the proxy"""
        if not self.token:
            self.get_token()

        message_id = f"msg-{datetime.now().timestamp()}"
        request_id = f"req-{datetime.now().timestamp()}"

        payload = {
            "jsonrpc": "2.0",
            "id": request_id,
            "method": "message/send",
            "params": {
                "contextId": self.context_id,
                "message": {
                    "messageId": message_id,
                    "role": "user",
                    "parts": [
                        {
                            "type": "text",
                            "text": text
                        }
                    ]
                }
            }
        }

        headers = {
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json"
        }

        response = requests.post(
            f"{self.proxy_url}/",
            headers=headers,
            json=payload
        )

        return response.json()

    def extract_response_text(self, response):
        """Extract agent response text from result"""
        try:
            if 'result' in response:
                history = response['result'].get('history', [])
                if history:
                    # Get last message (agent response)
                    last_msg = history[-1]
                    if last_msg.get('role') == 'agent':
                        parts = last_msg.get('parts', [])
                        if parts:
                            return parts[0].get('text', '')
            elif 'error' in response:
                return f"Error: {response['error']['message']}"
        except Exception as e:
            return f"Failed to parse response: {e}"
        return "No response"

# Usage
if __name__ == "__main__":
    client = MCSProxyClient(
        proxy_url="http://localhost:2009",
        app_id="1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"
    )

    # Send a message
    response = client.send_message("Hello! What can you help me with?")
    print("Agent response:", client.extract_response_text(response))

    # Continue conversation
    response = client.send_message("Tell me more")
    print("Agent response:", client.extract_response_text(response))
```

### Example 3: Node.js/TypeScript

```typescript
import axios from 'axios';
import { exec } from 'child_process';
import { promisify } from 'util';

const execAsync = promisify(exec);

interface MessagePart {
  type: string;
  text: string;
}

interface Message {
  messageId: string;
  role: string;
  parts: MessagePart[];
}

interface A2ARequest {
  jsonrpc: string;
  id: string;
  method: string;
  params: {
    contextId: string;
    message: Message;
  };
}

class MCSProxyClient {
  private proxyUrl: string;
  private appId: string;
  private token: string | null = null;
  private contextId: string;

  constructor(proxyUrl: string, appId: string) {
    this.proxyUrl = proxyUrl;
    this.appId = appId;
    this.contextId = `node-client-${Date.now()}`;
  }

  async getToken(): Promise<string> {
    const { stdout } = await execAsync(
      `az account get-access-token --resource api://${this.appId}`
    );
    const tokenData = JSON.parse(stdout);
    this.token = tokenData.accessToken;
    return this.token;
  }

  async sendMessage(text: string): Promise<any> {
    if (!this.token) {
      await this.getToken();
    }

    const messageId = `msg-${Date.now()}`;
    const requestId = `req-${Date.now()}`;

    const payload: A2ARequest = {
      jsonrpc: '2.0',
      id: requestId,
      method: 'message/send',
      params: {
        contextId: this.contextId,
        message: {
          messageId,
          role: 'user',
          parts: [{ type: 'text', text }]
        }
      }
    };

    const response = await axios.post(
      `${this.proxyUrl}/`,
      payload,
      {
        headers: {
          'Authorization': `Bearer ${this.token}`,
          'Content-Type': 'application/json'
        }
      }
    );

    return response.data;
  }

  extractResponseText(response: any): string {
    try {
      if (response.result) {
        const history = response.result.history || [];
        if (history.length > 0) {
          const lastMsg = history[history.length - 1];
          if (lastMsg.role === 'agent' && lastMsg.parts?.length > 0) {
            return lastMsg.parts[0].text || '';
          }
        }
      } else if (response.error) {
        return `Error: ${response.error.message}`;
      }
    } catch (e) {
      return `Failed to parse response: ${e}`;
    }
    return 'No response';
  }
}

// Usage
async function main() {
  const client = new MCSProxyClient(
    'http://localhost:2009',
    '1e5ee70f-eb2f-42c7-ab71-3874b43a02ca'
  );

  // Send a message
  const response1 = await client.sendMessage('Hello! What can you help me with?');
  console.log('Agent:', client.extractResponseText(response1));

  // Continue conversation
  const response2 = await client.sendMessage('Tell me more');
  console.log('Agent:', client.extractResponseText(response2));
}

main().catch(console.error);
```

### Example 4: C# / .NET

```csharp
using System;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Azure.Identity;
using Azure.Core;

public class MCSProxyClient
{
    private readonly string _proxyUrl;
    private readonly string _appId;
    private readonly HttpClient _httpClient;
    private readonly string _contextId;
    private string _token;

    public MCSProxyClient(string proxyUrl, string appId)
    {
        _proxyUrl = proxyUrl;
        _appId = appId;
        _httpClient = new HttpClient();
        _contextId = $"dotnet-client-{DateTimeOffset.Now.ToUnixTimeSeconds()}";
    }

    public async Task<string> GetTokenAsync()
    {
        var credential = new AzureCliCredential();
        var tokenRequestContext = new TokenRequestContext(
            new[] { $"api://{_appId}/.default" }
        );
        var token = await credential.GetTokenAsync(tokenRequestContext);
        _token = token.Token;
        return _token;
    }

    public async Task<JsonDocument> SendMessageAsync(string text)
    {
        if (string.IsNullOrEmpty(_token))
        {
            await GetTokenAsync();
        }

        var messageId = $"msg-{DateTimeOffset.Now.ToUnixTimeSeconds()}";
        var requestId = $"req-{DateTimeOffset.Now.ToUnixTimeSeconds()}";

        var payload = new
        {
            jsonrpc = "2.0",
            id = requestId,
            method = "message/send",
            @params = new
            {
                contextId = _contextId,
                message = new
                {
                    messageId,
                    role = "user",
                    parts = new[]
                    {
                        new { type = "text", text }
                    }
                }
            }
        };

        var json = JsonSerializer.Serialize(payload);
        var content = new StringContent(json, Encoding.UTF8, "application/json");

        var request = new HttpRequestMessage(HttpMethod.Post, $"{_proxyUrl}/");
        request.Headers.Add("Authorization", $"Bearer {_token}");
        request.Content = content;

        var response = await _httpClient.SendAsync(request);
        var responseJson = await response.Content.ReadAsStringAsync();

        return JsonDocument.Parse(responseJson);
    }

    public string ExtractResponseText(JsonDocument response)
    {
        try
        {
            if (response.RootElement.TryGetProperty("result", out var result))
            {
                if (result.TryGetProperty("history", out var history))
                {
                    var historyArray = history.EnumerateArray();
                    JsonElement lastMsg = default;

                    foreach (var msg in historyArray)
                    {
                        lastMsg = msg;
                    }

                    if (lastMsg.TryGetProperty("role", out var role) &&
                        role.GetString() == "agent")
                    {
                        if (lastMsg.TryGetProperty("parts", out var parts))
                        {
                            var firstPart = parts.EnumerateArray().FirstOrDefault();
                            if (firstPart.TryGetProperty("text", out var textProp))
                            {
                                return textProp.GetString();
                            }
                        }
                    }
                }
            }
            else if (response.RootElement.TryGetProperty("error", out var error))
            {
                return $"Error: {error.GetProperty("message").GetString()}";
            }
        }
        catch (Exception e)
        {
            return $"Failed to parse response: {e.Message}";
        }
        return "No response";
    }
}

// Usage
class Program
{
    static async Task Main(string[] args)
    {
        var client = new MCSProxyClient(
            "http://localhost:2009",
            "1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"
        );

        var response = await client.SendMessageAsync("Hello! What can you help me with?");
        Console.WriteLine($"Agent: {client.ExtractResponseText(response)}");
    }
}
```

---

## Common Patterns

### Pattern 1: Multi-turn Conversation

**Keep the same contextId across messages:**

```python
client = MCSProxyClient("http://localhost:2009", "your-app-id")

# All these share the same context
client.send_message("My name is Alice")
client.send_message("What is my name?")  # Agent should remember
client.send_message("Tell me more")      # Continues conversation
```

### Pattern 2: Multiple Simultaneous Conversations

**Use different contextIds:**

```python
# Conversation 1
client1 = MCSProxyClient("http://localhost:2009", "your-app-id")
client1.context_id = "user-123-session-1"
client1.send_message("Hello")

# Conversation 2 (completely separate)
client2 = MCSProxyClient("http://localhost:2009", "your-app-id")
client2.context_id = "user-456-session-1"
client2.send_message("Hi there")
```

### Pattern 3: Error Handling

```python
def safe_send(client, text):
    try:
        response = client.send_message(text)

        if 'error' in response:
            error = response['error']

            if error['code'] == 401:
                # Token expired, refresh and retry
                client.get_token()
                return safe_send(client, text)
            else:
                print(f"Error: {error['message']}")
                return None

        return response
    except requests.exceptions.ConnectionError:
        print("Cannot connect to proxy server")
        return None
    except requests.exceptions.Timeout:
        print("Request timed out")
        return None
```

### Pattern 4: Token Refresh

```python
class MCSProxyClient:
    def __init__(self, proxy_url, app_id):
        self.proxy_url = proxy_url
        self.app_id = app_id
        self.token = None
        self.token_expiry = None

    def get_token(self):
        result = subprocess.run(
            ["az", "account", "get-access-token",
             "--resource", f"api://{self.app_id}"],
            capture_output=True,
            text=True
        )
        token_data = json.loads(result.stdout)
        self.token = token_data['accessToken']
        self.token_expiry = datetime.fromtimestamp(token_data['expires_on'])
        return self.token

    def ensure_valid_token(self):
        if not self.token or datetime.now() >= self.token_expiry:
            self.get_token()

    def send_message(self, text):
        self.ensure_valid_token()
        # ... rest of send logic
```

---

## Troubleshooting

### Issue: 401 Unauthorized

**Symptoms:** Getting unauthorized error even with token

**Possible causes:**
1. Token expired
2. Token for wrong audience
3. Token not in Bearer format
4. AUTH_MODE mismatch

**Debug:**
```bash
# Check token claims
echo $TOKEN | cut -d. -f2 | base64 -d | jq .

# Verify audience matches
# Should be: api://1e5ee70f-eb2f-42c7-ab71-3874b43a02ca

# Check Authorization header format
# Correct: "Bearer eyJ0eXA..."
# Wrong: "eyJ0eXA..." (missing Bearer prefix)
```

### Issue: Connection Refused

**Symptoms:** Can't connect to proxy

**Check:**
```bash
# Is server running?
curl http://localhost:2009/health

# Check if port is open
lsof -i :2009

# Start server if needed
uv run python3 proxy.py
```

### Issue: Slow Response Times

**Symptoms:** Requests take 5-10 seconds

**This is normal!** Copilot Studio API calls typically take 3-8 seconds per request.

**Optimize:**
- Use concurrent requests for multiple conversations
- Consider caching for common questions (if applicable)
- Monitor Copilot Studio performance in Power Platform admin center

### Issue: Conversation Not Maintained

**Symptoms:** Agent doesn't remember previous messages

**Check:**
1. **Using same contextId?**
   ```python
   # Wrong - creates new conversation each time
   client.context_id = f"new-{datetime.now()}"

   # Right - reuses same conversation
   client.context_id = "my-session"
   ```

2. **Agent configuration in Copilot Studio**
   - Verify agent has conversation history enabled
   - Check if agent uses context variables

3. **Check proxy logs**
   ```bash
   tail -f /tmp/proxy.log | grep "conversation ID"
   # Should show same ID being reused
   ```

---

## Learning Resources

### Understanding A2A Protocol
- **A2A SDK Documentation:** https://github.com/microsoft/a2a
- **JSON-RPC 2.0 Spec:** https://www.jsonrpc.org/specification

### Understanding OBO Flow
- **Microsoft Docs:** https://learn.microsoft.com/en-us/azure/active-directory/develop/v2-oauth2-on-behalf-of-flow
- **When to use OBO:** Middle-tier services calling downstream APIs

### Understanding JWT
- **JWT.io:** https://jwt.io (decode and inspect JWTs)
- **JWT Best Practices:** https://tools.ietf.org/html/rfc8725

### Copilot Studio
- **Copilot Studio Docs:** https://learn.microsoft.com/en-us/microsoft-copilot-studio/
- **Direct-to-Engine API:** Copilot Studio admin documentation

---

## Sample Projects

### Complete Chat CLI

See `examples/chat_cli.py` (can be created):
- Interactive command-line chat
- Token management
- Conversation history
- Error handling

### Web Chat Interface

See `examples/web_chat/` (can be created):
- HTML/JavaScript chat UI
- MSAL.js for token acquisition
- Real-time messaging
- Responsive design

### Slack Bot Integration

See `examples/slack_bot/` (can be created):
- Slack bot using this proxy
- Per-user conversations
- Slash commands
- Event handling

---

## Best Practices

### 1. Token Management
- ✅ Cache tokens until expiry
- ✅ Handle token refresh gracefully
- ✅ Don't store tokens in code
- ✅ Use secure token storage

### 2. Error Handling
- ✅ Retry on transient failures
- ✅ Log errors for debugging
- ✅ Provide meaningful error messages
- ✅ Implement circuit breaker for repeated failures

### 3. Performance
- ✅ Reuse HTTP connections
- ✅ Use concurrent requests when possible
- ✅ Implement reasonable timeouts
- ✅ Monitor response times

### 4. Security
- ✅ Always use HTTPS in production
- ✅ Validate all responses
- ✅ Don't log sensitive data
- ✅ Implement rate limiting

---

## Summary

You now know:
- ✅ How the proxy architecture works
- ✅ The OBO authentication flow
- ✅ How to call the API from multiple languages
- ✅ Common integration patterns
- ✅ How to troubleshoot issues

**Next Steps:**
1. Try the example clients above
2. Build your own integration
3. Share your learnings!

For more help, see:
- `TESTING_RESULTS.md` - Test results and findings
- `DEPLOYMENT_GUIDE.md` - Deployment options
- `QUICKSTART.md` - Quick setup guide
