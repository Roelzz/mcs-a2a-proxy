#!/bin/bash
# Test script for MCS Proxy A2A Server

PORT=${PORT:-2009}
BASE_URL="http://localhost:$PORT"

echo "Testing MCS Proxy A2A Server on $BASE_URL"
echo ""

# Test 1: Health check
echo "1. Testing health endpoint..."
curl -s "$BASE_URL/health" | jq '.' || echo "Health check failed"
echo ""

# Test 2: Agent card
echo "2. Testing agent card..."
curl -s "$BASE_URL/.well-known/agent.json" | jq '.name, .version' || echo "Agent card failed"
echo ""

# Test 3: Send message (JSON-RPC)
echo "3. Testing message send..."
curl -X POST "$BASE_URL/" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "method": "message/send",
    "params": {
      "message": {
        "messageId": "test-msg-001",
        "role": "user",
        "parts": [{"text": "Hello, this is a test message"}]
      },
      "contextId": "test-context-001"
    },
    "id": 1
  }' | jq '.'

echo ""
echo "Test complete!"
