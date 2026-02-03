#!/bin/bash
set -e

echo "=========================================="
echo "Testing Multi-Tenant Hybrid Authentication"
echo "=========================================="

# Configuration
PROXY_URL="http://localhost:2009"

echo ""
echo "Test 1: Health check (should work without auth)"
curl -s "${PROXY_URL}/health" | jq '.'

echo ""
echo "Test 2: Unauthorized request (should return 401)"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -X POST "${PROXY_URL}/" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "1",
    "method": "message/send",
    "params": {
      "contextId": "test-context",
      "message": {
        "messageId": "1",
        "role": "user",
        "parts": [{"type": "text", "text": "Hello"}]
      }
    }
  }')

if [ "$HTTP_CODE" = "401" ]; then
  echo "✓ Correctly returned 401 Unauthorized"
else
  echo "✗ Expected 401, got $HTTP_CODE"
  exit 1
fi

echo ""
echo "Test 3: Invalid Basic auth (should return 401)"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -X POST "${PROXY_URL}/" \
  -u "invalid-client:invalid-secret" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc": "2.0",
    "id": "2",
    "method": "message/send",
    "params": {
      "contextId": "test-context",
      "message": {
        "messageId": "2",
        "role": "user",
        "parts": [{"type": "text", "text": "Hello"}]
      }
    }
  }')

if [ "$HTTP_CODE" = "401" ]; then
  echo "✓ Correctly rejected invalid credentials"
else
  echo "✗ Expected 401, got $HTTP_CODE"
  exit 1
fi

echo ""
echo "=========================================="
echo "Basic authentication tests passed!"
echo "=========================================="
echo ""
echo "To test JWT authentication:"
echo "1. Set AUTH_MODE=hybrid in .env"
echo "2. Configure ALLOWED_TENANTS with customer tenant IDs"
echo "3. Get a JWT token from a customer tenant:"
echo "   az account get-access-token --tenant CUSTOMER_TENANT_ID --resource api://YOUR_CLIENT_ID"
echo ""
echo "To test client credentials authentication:"
echo "1. Configure CUSTOMER_CREDENTIALS in .env"
echo "2. Call the proxy with Basic auth:"
echo "   curl -u 'client-id:client-secret' ..."
