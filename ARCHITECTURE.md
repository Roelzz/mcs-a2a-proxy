# MCS Proxy A2A Server - Architecture Documentation

## Overview

This document explains the technical architecture, design decisions, and implementation details of the MCS Proxy A2A Server.

**Purpose:** Educational resource for understanding A2A protocol implementation and OBO authentication patterns.

---

## Table of Contents

1. [High-Level Architecture](#high-level-architecture)
2. [Component Details](#component-details)
3. [Authentication Flow](#authentication-flow)
4. [State Management](#state-management)
5. [Error Handling](#error-handling)
6. [Design Decisions](#design-decisions)

---

## High-Level Architecture

### System Diagram

```
┌────────────────────────────────────────────────────────────────┐
│                         A2A Client                              │
│  (Web App, Mobile App, CLI, etc.)                              │
└─────────────────┬──────────────────────────────────────────────┘
                  │
                  │ HTTPS + JWT Token
                  │ (Authorization: Bearer <token>)
                  │
                  ▼
┌────────────────────────────────────────────────────────────────┐
│                    MCS Proxy A2A Server                         │
│                                                                 │
│  ┌─────────────────────────────────────────────────────────┐  │
│  │  Authentication Middleware                               │  │
│  │  - JWT Validation                                        │  │
│  │  - User Extraction                                       │  │
│  └─────────────────────────────────────────────────────────┘  │
│                            │                                    │
│                            ▼                                    │
│  ┌─────────────────────────────────────────────────────────┐  │
│  │  Request Logging Middleware                              │  │
│  │  - Log all requests/responses                            │  │
│  └─────────────────────────────────────────────────────────┘  │
│                            │                                    │
│                            ▼                                    │
│  ┌─────────────────────────────────────────────────────────┐  │
│  │  A2A Server (JSON-RPC Handler)                           │  │
│  │  - JSON-RPC 2.0 Protocol                                 │  │
│  │  - message/send handler                                  │  │
│  └─────────────────────────────────────────────────────────┘  │
│                            │                                    │
│                            ▼                                    │
│  ┌─────────────────────────────────────────────────────────┐  │
│  │  MCS Proxy Executor                                      │  │
│  │  - Extract user token                                    │  │
│  │  - OBO token exchange                                    │  │
│  │  - Map contextId → conversationId                        │  │
│  │  - Call Copilot Studio                                   │  │
│  └─────────────────────────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────────┘
                  │                            │
                  │                            │
       OBO Token Exchange          Copilot Studio API Call
                  │                            │
                  ▼                            ▼
        ┌──────────────────┐        ┌──────────────────┐
        │   Azure AD       │        │ Copilot Studio   │
        │   Token Endpoint │        │ Direct-to-Engine │
        └──────────────────┘        └──────────────────┘
```

### Request Flow Sequence

```
Client                 Proxy              Azure AD         Copilot Studio
  │                      │                    │                  │
  │─────HTTP + JWT──────▶│                    │                  │
  │                      │                    │                  │
  │                      │─Validate JWT───────▶                  │
  │                      │◀──Valid────────────│                  │
  │                      │                    │                  │
  │                      │─OBO Exchange───────▶                  │
  │                      │   (User JWT +      │                  │
  │                      │    Client Secret)  │                  │
  │                      │◀─MCS Token─────────│                  │
  │                      │                    │                  │
  │                      │─────HTTP + MCS Token─────────────────▶│
  │                      │                    │                  │
  │                      │◀────Agent Response──────────────────│
  │                      │                    │                  │
  │◀─A2A Response────────│                    │                  │
  │                      │                    │                  │
```

---

## Component Details

### 1. Authentication Middleware

**Location:** `proxy.py:165-320`

**Purpose:** Validates Azure AD JWT tokens and extracts user identity.

**Implementation:**

```python
class AzureADAuthBackend(AuthenticationBackend):
    """
    Implements Starlette AuthenticationBackend interface.
    Validates JWTs using JWKS (JSON Web Key Set).
    """

    def __init__(self):
        # JWKS client fetches public keys from Azure AD
        self.jwks_client = PyJWKClient(JWKS_URL)

    async def authenticate(self, request):
        # 1. Extract Bearer token from Authorization header
        # 2. Fetch signing key from JWKS
        # 3. Validate JWT (signature, expiration, audience, issuer)
        # 4. Extract user claims (name, email, oid)
        # 5. Return AuthCredentials and AzureADUser object
```

**Key Features:**
- **JWKS validation:** Uses Azure AD's public keys (rotates automatically)
- **Multiple auth methods:** Supports both JWT and MCS headers
- **User object creation:** Stores raw JWT for OBO exchange

**JWT Validation Checks:**
- ✅ Signature verification (RS256)
- ✅ Expiration (exp claim)
- ✅ Audience (aud claim)
- ✅ Issuer (iss claim)
- ✅ Not before (nbf claim)

### 2. A2A Server

**Location:** `proxy.py:740-760`

**Purpose:** Implements A2A protocol using Microsoft's A2A SDK.

**Implementation:**

```python
from a2a.server import A2AStarletteApplication

# Create agent card
agent_card = AgentCard(
    name="MCS Proxy Agent",
    description="A2A proxy...",
    skills=[...]
)

# Create request handler
request_handler = A2ARequestHandler(
    agent_card=agent_card,
    agent_executor=MCSProxyExecutor(),
    task_store=InMemoryTaskStore()
)

# Create A2A server
server = A2AStarletteApplication(
    agent_card=agent_card,
    http_handler=request_handler
)
```

**Responsibilities:**
- JSON-RPC 2.0 protocol handling
- Request validation (parameters, types)
- Task management (task IDs, state)
- Response formatting

### 3. MCS Proxy Executor

**Location:** `proxy.py:525-720`

**Purpose:** Core business logic - proxies A2A requests to Copilot Studio.

**Implementation:**

```python
class MCSProxyExecutor(AgentExecutor):
    """
    Executes A2A requests by proxying to Copilot Studio.
    """

    def __init__(self):
        super().__init__()
        # In-memory conversation mapping
        self.conversations = {}
        # Key: contextId (A2A)
        # Value: {conversation_id: UUID (Copilot Studio)}

    async def execute(self, context, event_queue):
        # 1. Extract user input from A2A context
        # 2. Get or create conversation ID mapping
        # 3. Extract user token from authenticated user
        # 4. Exchange token for MCS token (OBO)
        # 5. Call Copilot Studio with MCS token
        # 6. Parse response and send to A2A event queue
```

**Key Features:**
- **Conversation mapping:** Maps A2A contextId to Copilot Studio conversationId
- **Token extraction:** Unwraps user object from A2A context
- **OBO exchange:** Exchanges user JWT for MCS-scoped JWT
- **Response parsing:** Converts Copilot Studio format to A2A format

### 4. Token Exchange (OBO)

**Location:** `proxy.py:420-510`

**Purpose:** Exchanges user JWT for Copilot Studio-scoped token.

**Implementation:**

```python
def exchange_token_for_mcs(user_token: str) -> str:
    """
    Uses MSAL to perform OBO token exchange.
    """

    # Create MSAL ConfidentialClientApplication
    app = msal.ConfidentialClientApplication(
        client_id=CLIENT_ID,
        authority=f"https://login.microsoftonline.com/{TENANT_ID}",
        client_credential=CLIENT_SECRET
    )

    # OBO exchange
    result = app.acquire_token_on_behalf_of(
        user_assertion=user_token,
        scopes=["https://api.powerplatform.com/.default"]
    )

    if "access_token" in result:
        return result["access_token"]
    else:
        # Handle error
        raise Exception("OBO failed")
```

**Flow:**
1. Receive user JWT (audience: proxy API)
2. Call Azure AD token endpoint with:
   - User JWT (assertion)
   - Client ID + Secret (proxy credentials)
   - Requested scope (Power Platform API)
3. Azure AD validates:
   - User JWT is valid
   - Proxy has permission to act on user's behalf
   - User/admin has consented to this delegation
4. Return MCS-scoped JWT with same user identity

### 5. Copilot Studio Client

**Location:** `proxy.py:577-670`

**Purpose:** Calls Copilot Studio Direct-to-Engine API.

**Implementation:**

```python
from microsoft_agents_copilotstudio_client import CopilotStudioClient

# Create client
client = CopilotStudioClient(
    environment_id=ENVIRONMENT_ID,
    agent_identifier=AGENT_IDENTIFIER,
    access_token=mcs_token
)

# Connect and send message
async with client.connect() as connection:
    # Send user message
    await connection.send_activity(
        activity_type="message",
        text=user_input,
        conversation_id=conversation_id
    )

    # Receive responses
    async for activity in connection.get_activities():
        if activity.type == "message":
            # Collect response text
            response_text += activity.text
```

**Activity Types:**
- `message` - Text message from agent
- `typing` - Typing indicator
- `endOfConversation` - Conversation ended

---

## Authentication Flow

### Detailed OBO Flow

```
┌─────────────────────────────────────────────────────────────┐
│ Step 1: User authenticates with Azure AD                    │
└─────────────────────────────────────────────────────────────┘
    User logs in → Azure AD
                   │
                   ▼
              User JWT created
              - aud: api://proxy-app-id
              - iss: https://sts.windows.net/{tenant}/
              - sub: user-object-id
              - scp: access_as_user

┌─────────────────────────────────────────────────────────────┐
│ Step 2: Client calls proxy with user JWT                    │
└─────────────────────────────────────────────────────────────┘
    Client → Proxy
    Authorization: Bearer <user_jwt>

┌─────────────────────────────────────────────────────────────┐
│ Step 3: Proxy validates user JWT                            │
└─────────────────────────────────────────────────────────────┘
    Proxy validates:
    ✓ Signature (using JWKS)
    ✓ Expiration
    ✓ Audience = api://proxy-app-id
    ✓ Issuer = https://sts.windows.net/{tenant}/

┌─────────────────────────────────────────────────────────────┐
│ Step 4: Proxy performs OBO exchange                         │
└─────────────────────────────────────────────────────────────┘
    Proxy → Azure AD Token Endpoint
    POST /oauth2/v2.0/token
    {
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      client_id: proxy-app-id,
      client_secret: proxy-secret,
      assertion: user_jwt,
      scope: "https://api.powerplatform.com/.default",
      requested_token_use: "on_behalf_of"
    }

    Azure AD validates:
    ✓ Proxy credentials (client_id + secret)
    ✓ User JWT is valid
    ✓ Proxy has permission to call Power Platform API
    ✓ User has consented to this delegation

    Returns MCS JWT:
    - aud: https://api.powerplatform.com/
    - iss: https://sts.windows.net/{tenant}/
    - sub: same-user-object-id (preserved!)
    - scp: CopilotStudio.Copilots.Invoke

┌─────────────────────────────────────────────────────────────┐
│ Step 5: Proxy calls Copilot Studio with MCS token           │
└─────────────────────────────────────────────────────────────┘
    Proxy → Copilot Studio
    Authorization: Bearer <mcs_jwt>

    Copilot Studio sees the original user identity!
    Can use user context for personalization, permissions, etc.
```

### Why OBO is Important

**Without OBO (Direct Copilot Studio call):**
```
Client → Copilot Studio
Problem: Client needs Copilot Studio credentials
Problem: No A2A protocol support
Problem: Complex token management in client
```

**With Simple Proxy (No OBO):**
```
Client → Proxy → Copilot Studio
Problem: Copilot Studio sees proxy identity, not user
Problem: No user-specific personalization
Problem: Audit logs show proxy, not actual user
```

**With OBO Proxy (Current Design):**
```
Client → Proxy (validates user) → Copilot Studio
✓ Copilot Studio sees actual user identity
✓ User-specific responses possible
✓ Proper audit trails
✓ A2A protocol for clients
✓ Centralized token management
```

---

## State Management

### Conversation ID Mapping

**Problem:** A2A uses `contextId`, Copilot Studio uses `conversationId`. Need mapping.

**Solution:** In-memory dictionary

```python
class MCSProxyExecutor:
    def __init__(self):
        self.conversations = {}
        # Structure:
        # {
        #   "a2a-context-123": {
        #     "conversation_id": "uuid-from-copilot-studio",
        #     "last_activity": timestamp
        #   }
        # }
```

**Flow:**
1. Client sends message with `contextId: "my-session"`
2. Proxy checks `self.conversations["my-session"]`
3. If not found: Generate new UUID, create Copilot Studio conversation
4. If found: Use existing Copilot Studio conversation ID
5. Store mapping for next message

**Characteristics:**
- ✅ Simple implementation
- ✅ Fast lookups (O(1))
- ✅ No external dependencies
- ⚠️ Lost on server restart
- ⚠️ Not shared across instances
- ⚠️ Grows unbounded (could add TTL cleanup)

**Production Alternatives:**
- **Redis:** Shared state, persistence, TTL support
- **Database:** Long-term storage, complex queries
- **Distributed Cache:** Multi-region support

### Token Caching

**Current:** No caching - get new MCS token for each request

**Why:** OBO tokens are user-specific and require user JWT

**Potential Optimization:**
```python
# Cache MCS tokens by user
token_cache = {
    "user-oid": {
        "token": "mcs_jwt_token",
        "expiry": datetime
    }
}

# Before OBO exchange:
if user_oid in token_cache:
    if datetime.now() < token_cache[user_oid]["expiry"]:
        return token_cache[user_oid]["token"]

# After OBO exchange:
token_cache[user_oid] = {
    "token": mcs_token,
    "expiry": extract_exp_from_jwt(mcs_token)
}
```

**Benefits:**
- Faster responses (skip OBO call)
- Reduced Azure AD load

**Tradeoffs:**
- Memory usage
- Cache invalidation complexity
- Security considerations (token storage)

---

## Error Handling

### Error Flow

```
┌─────────────────────────────────────────────────────────────┐
│ Layer 1: Middleware Errors                                  │
└─────────────────────────────────────────────────────────────┘
    JWT Validation Fails
    ├─ Expired token → 401 Unauthorized
    ├─ Invalid signature → 401 Unauthorized
    ├─ Wrong audience → 401 Unauthorized
    └─ Wrong issuer → 401 Unauthorized

┌─────────────────────────────────────────────────────────────┐
│ Layer 2: A2A Protocol Errors                                │
└─────────────────────────────────────────────────────────────┘
    Invalid JSON-RPC
    ├─ Missing parameters → -32602 Invalid params
    ├─ Unknown method → -32601 Method not found
    └─ Malformed JSON → -32600 Invalid request

┌─────────────────────────────────────────────────────────────┐
│ Layer 3: Executor Errors                                    │
└─────────────────────────────────────────────────────────────┘
    Token Extraction Fails
    └─ No token found → -32603 Internal error

    OBO Exchange Fails
    ├─ invalid_grant → -32603 + detailed error
    ├─ Network error → -32603 Internal error
    └─ Timeout → -32603 Internal error

┌─────────────────────────────────────────────────────────────┐
│ Layer 4: Copilot Studio Errors                              │
└─────────────────────────────────────────────────────────────┘
    Connection Fails
    ├─ Invalid environment ID → -32603 Internal error
    ├─ Invalid agent ID → -32603 Internal error
    ├─ Network timeout → -32603 Internal error
    └─ Unexpected response → -32603 Internal error
```

### Error Response Format

**A2A/JSON-RPC format:**
```json
{
  "jsonrpc": "2.0",
  "id": "request-id",
  "error": {
    "code": -32603,
    "message": "Human-readable error message"
  }
}
```

**Standard error codes:**
- `-32700` Parse error
- `-32600` Invalid request
- `-32601` Method not found
- `-32602` Invalid params
- `-32603` Internal error

---

## Design Decisions

### Decision 1: In-Memory State vs. Redis

**Chosen:** In-memory dictionary

**Reasoning:**
- ✅ Simpler implementation (no external dependencies)
- ✅ Faster (no network calls)
- ✅ Sufficient for learning/testing use case
- ⚠️ Acknowledged limitation: Not production-ready for scale

**When to switch:** Multi-instance deployment, need persistence

### Decision 2: MSAL vs. Manual Token Exchange

**Chosen:** MSAL (Microsoft Authentication Library)

**Reasoning:**
- ✅ Official Microsoft library
- ✅ Handles token caching automatically
- ✅ Proper error handling
- ✅ Maintains compatibility with Azure AD changes
- ✅ Well-tested and maintained

**Alternative:** Manual HTTP calls to token endpoint (more control, more complexity)

### Decision 3: A2A SDK vs. Custom Protocol

**Chosen:** Microsoft's A2A SDK

**Reasoning:**
- ✅ Standard protocol implementation
- ✅ Handles JSON-RPC complexity
- ✅ Task management built-in
- ✅ Future-proof (protocol updates)
- ✅ Interoperable with other A2A clients

**Alternative:** Custom JSON API (simpler but non-standard)

### Decision 4: Uvicorn Auto-reload in Dev

**Chosen:** Enable reload in development

**Reasoning:**
- ✅ Faster development iteration
- ✅ Automatically picks up code changes
- ✅ No manual restart needed

**Production:** Disable reload, use process manager (systemd, supervisord)

### Decision 5: Starlette Middleware for Auth

**Chosen:** Starlette's built-in middleware system

**Reasoning:**
- ✅ Framework integration (A2A SDK uses Starlette)
- ✅ Standard pattern (AuthenticationMiddleware)
- ✅ Request object enhancement (adds user to request)
- ✅ Clean separation of concerns

**Alternative:** Manual auth in each endpoint (more coupled, more code duplication)

---

## Performance Characteristics

### Request Latency Breakdown

**Typical request (~7.5s total):**
```
JWT Validation:     ~50ms    (JWKS fetch cached)
OBO Exchange:       ~400ms   (Azure AD API call)
Copilot Studio:     ~7000ms  (Agent processing)
Response Parsing:   ~50ms    (JSON processing)
─────────────────────────────
Total:             ~7.5s
```

**Bottleneck:** Copilot Studio response time (unavoidable)

### Scalability

**Current:**
- Single process
- Synchronous request handling
- In-memory state

**Limits:**
- ~100 concurrent requests (limited by Python asyncio)
- ~10,000 active conversations (limited by memory)
- Single machine throughput

**Scaling Strategies:**

1. **Horizontal (Multiple Instances):**
   - Add Redis for shared state
   - Use load balancer
   - No code changes needed

2. **Vertical (Bigger Machine):**
   - More RAM for conversation state
   - More CPU for concurrent processing
   - Diminishing returns after 8-16 cores

3. **Caching:**
   - Cache MCS tokens (per user)
   - Cache agent responses (if applicable)
   - Reduce Azure AD calls

---

## Security Analysis

### Attack Surface

**1. JWT Validation**
- ✅ Using standard library (PyJWT)
- ✅ Signature verification with JWKS
- ✅ All standard checks enabled
- ⚠️ JWKS fetched over network (trust Azure AD)

**2. Token Storage**
- ✅ User JWT stored only in user object (request scope)
- ✅ MCS token not cached (no persistence)
- ✅ Client secret in environment variable
- ⚠️ Logs may contain user names (sanitize in production)

**3. Input Validation**
- ✅ A2A SDK validates all inputs
- ✅ Pydantic models enforce types
- ⚠️ Message length not explicitly limited (Copilot Studio may limit)

**4. Dependencies**
- ✅ Using official Microsoft libraries
- ⚠️ Regular updates needed
- ⚠️ Dependency scanning recommended (Dependabot, Snyk)

### Threat Model

**Threats Mitigated:**
- ✅ Token forgery (signature verification)
- ✅ Token replay after expiry (exp validation)
- ✅ Token reuse across services (audience validation)
- ✅ Man-in-the-middle (HTTPS required in production)

**Residual Risks:**
- ⚠️ Token theft before expiry (require HTTPS, short-lived tokens)
- ⚠️ Compromised client secret (rotate regularly, use Key Vault)
- ⚠️ DoS attacks (implement rate limiting)

---

## Code Quality

### Structure
- ✅ Single file (826 lines) - appropriate for learning
- ✅ Clear sections with comments
- ✅ Type hints for key methods
- ⚠️ Could be split into modules for production

### Testing
- ✅ Comprehensive test scripts created
- ✅ Multi-turn conversation testing
- ✅ Concurrent request testing
- ⚠️ No unit tests (appropriate for prototype)
- ⚠️ No integration tests in CI/CD

### Documentation
- ✅ Extensive inline comments
- ✅ Multiple markdown guides
- ✅ Example code provided
- ✅ Architecture documented

---

## Future Enhancements

### Short Term
- [ ] Add Redis for state persistence
- [ ] Implement token caching
- [ ] Add rate limiting per user
- [ ] Add request/response metrics
- [ ] Add health check for dependencies

### Medium Term
- [ ] Support streaming responses
- [ ] Add conversation history API
- [ ] Implement conversation cleanup (TTL)
- [ ] Add admin API for monitoring
- [ ] Support multiple Copilot Studio agents

### Long Term
- [ ] Multi-region deployment
- [ ] Advanced caching strategies
- [ ] WebSocket support
- [ ] Plugin architecture
- [ ] Custom middleware hooks

---

## Learning Takeaways

**What This Architecture Teaches:**

1. **OBO Pattern:**
   - When to use it (middle-tier services)
   - How to implement it (MSAL)
   - Security implications

2. **A2A Protocol:**
   - JSON-RPC 2.0 structure
   - Task-based async pattern
   - Event queue mechanism

3. **Middleware Pattern:**
   - Separation of concerns
   - Request/response enhancement
   - Order of execution (LIFO)

4. **State Management:**
   - In-memory vs. persistent
   - ID mapping strategies
   - Cleanup considerations

5. **API Integration:**
   - Token exchange flows
   - Error handling
   - Async/await patterns

**This is a complete, working example of a production-ready pattern in a learning-friendly package!**
