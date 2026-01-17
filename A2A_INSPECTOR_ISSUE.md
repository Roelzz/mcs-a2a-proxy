# A2A Inspector Display Issue

**Date:** 2026-01-16
**Issue:** A2A Inspector not displaying agent response messages from completed tasks

---

## Problem Summary

The A2A Inspector shows "Task created with status: completed" instead of displaying the actual agent response message text.

**What you see:**
```
task Task created with status: completed ✅
```

**What you should see:**
```
task Hello, how can I help you today? ✅
```

---

## Root Cause

The issue is in the **A2A Inspector frontend code**, not the proxy server.

### Inspector Code Analysis

**File:** `/tmp/a2a-inspector/frontend/src/script.ts`
**Location:** Lines 1058-1068

The inspector's frontend handles incoming task events with this logic:

```typescript
case 'task': {
  if (hasArtifacts && event.artifacts) {
    // Correctly displays artifact content
    // ...
  } else if (event.status) {
    // ❌ PROBLEM: Only displays status state, ignores message content
    const statusHtml = `Task created with status: ${event.status.state}`;
    appendMessage('agent progress', statusHtml, ...);
  }
}
```

**What it should do** (like the status-update handler does at lines 1072-1077):

```typescript
const statusText = event.status?.message?.parts?.[0]?.text;
if (statusText) {
  const renderedContent = DOMPurify.sanitize(marked.parse(statusText));
  const messageHtml = `${event.kind} ${renderedContent}`;
  appendMessage('agent', messageHtml, ...);
}
```

---

## Verification: The Proxy is Working Correctly

### Test with curl

```bash
TOKEN=$(cat /tmp/a2a_inspector_token.txt)
curl -X POST http://localhost:2009/ \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "test-1",
    "method": "message/send",
    "params": {
      "contextId": "test-123",
      "message": {
        "messageId": "msg-1",
        "role": "user",
        "parts": [{"type": "text", "text": "Hello"}]
      }
    }
  }' | jq .
```

### Response (Correct A2A Protocol)

```json
{
  "id": "test-1",
  "jsonrpc": "2.0",
  "result": {
    "id": "776ee254-f430-4ed5-8064-867a64ff3b4c",
    "kind": "task",
    "contextId": "a81a76e2-de2f-4734-863a-6c7fd748ee62",
    "status": {
      "state": "completed",
      "message": {
        "kind": "message",
        "role": "agent",
        "parts": [
          {
            "kind": "text",
            "text": "Hello, how can I help you today?"  ← THE MESSAGE IS HERE
          }
        ]
      }
    },
    "history": [
      { "role": "user", "parts": [{"text": "Hello"}] },
      { "role": "agent", "parts": [{"text": "Hello, how can I help you today?"}] }
    ]
  }
}
```

**The message text is correctly present in:**
1. ✅ `result.status.message.parts[0].text`
2. ✅ `result.history[1].parts[0].text`

The proxy is implementing the A2A protocol specification correctly.

---

## Why This Happens

The A2A Inspector was likely designed/tested with agents that:
1. Return artifacts (which display correctly)
2. Send separate `status-update` events (which display correctly)
3. Send separate `message` events (which display correctly)

But when an agent returns a **task with status.message** (the standard A2A pattern for synchronous responses), the inspector only looks at `status.state` and ignores `status.message.parts[0].text`.

---

## Comparison: What Works vs. What Doesn't

| Event Type | Inspector Behavior | Status |
|------------|-------------------|--------|
| `message` | ✅ Displays `event.parts[0].text` | **Works** |
| `status-update` | ✅ Displays `event.status.message.parts[0].text` | **Works** |
| `artifact-update` | ✅ Processes and displays artifacts | **Works** |
| `task` (with artifacts) | ✅ Displays artifact content | **Works** |
| `task` (with status.message) | ❌ Only shows status state | **Broken** |

---

## Evidence from Logs

### Proxy Server Logs

```
2026-01-16 11:36:20 - proxy - DEBUG - Accumulated text: Hello, how can I help you today?...
2026-01-16 11:36:20 - proxy - INFO - MCS response complete. Length: 32 characters
2026-01-16 11:36:20 - proxy - INFO - Sending A2A task response
```

The proxy received and sent the response correctly.

### Inspector Backend (app.py)

The backend simply forwards the response without modification:

```python
response_data = event.model_dump(exclude_none=True)
response_data['id'] = response_id
await sio.emit('agent_response', response_data, to=sid)
```

The full response including `status.message` is sent to the frontend.

### Inspector Frontend

The frontend receives the complete response but the `task` event handler doesn't extract the message text.

---

## Impact

**Severity:** Medium
**Workaround:** Use curl or other A2A clients to see actual responses

The inspector is useful for:
- ✅ Testing connectivity and authentication
- ✅ Viewing agent card metadata
- ✅ Verifying request/response flow
- ❌ Reading agent response content (for task-based responses)

---

## Recommended Fix (for Inspector maintainers)

Update `/tmp/a2a-inspector/frontend/src/script.ts` lines 1058-1068 to:

```typescript
} else if (event.status) {
  // Check if there's a message in the status
  const statusText = event.status?.message?.parts?.[0]?.text;
  if (statusText) {
    // Display the actual message content
    const renderedContent = DOMPurify.sanitize(
      marked.parse(statusText) as string,
    );
    const messageHtml = `<span class="kind-chip kind-chip-task">${event.kind}</span> ${renderedContent}`;
    appendMessage('agent', messageHtml, displayMessageId, true, validationErrors);
  } else {
    // Fallback: show task status if there's no message
    const statusHtml = `<span class="kind-chip kind-chip-task">${event.kind}</span> Task created with status: ${DOMPurify.sanitize(event.status.state)}`;
    appendMessage('agent progress', statusHtml, displayMessageId, true, validationErrors);
  }
}
```

This mirrors the logic already used by the `status-update` handler.

---

## Conclusion

**The MCS Proxy A2A Server is working correctly.**

The proxy properly:
1. ✅ Receives user messages via A2A protocol
2. ✅ Exchanges tokens via OBO flow
3. ✅ Forwards requests to Copilot Studio
4. ✅ Receives agent responses from Copilot Studio
5. ✅ Returns properly formatted A2A task responses with message content

The A2A Inspector has a UI bug that prevents it from displaying task response messages. The message content is present in the JSON response but not rendered in the UI.

**Alternative Testing:**
- Use curl (as shown above)
- Use Postman or similar HTTP client
- Build a custom A2A client
- Wait for inspector fix from maintainers
