#!/bin/bash
#
# Test Script for MCS Proxy A2A Server (After Consent)
# Run this after granting API permissions to verify everything works
#

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Load configuration from .env
if [ -f .env ]; then
    export $(grep -v '^#' .env | grep -E '^(PORT|AZURE_AD_CLIENT_ID)=' | xargs)
fi

APP_ID="${AZURE_AD_CLIENT_ID:-1e5ee70f-eb2f-42c7-ab71-3874b43a02ca}"
PORT="${PORT:-2009}"
SERVER_URL="http://localhost:${PORT}"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}MCS Proxy A2A Server - Test Suite${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Check if server is running
echo -e "${YELLOW}Checking if server is running...${NC}"
if curl -s "$SERVER_URL/health" > /dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Server is running"
else
    echo -e "${RED}✗${NC} Server is not running"
    echo -e "${YELLOW}Start the server first:${NC}"
    echo -e "  cd /Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server"
    echo -e "  uv run python3 proxy.py"
    exit 1
fi

# Check Azure CLI login
echo ""
echo -e "${YELLOW}Checking Azure CLI authentication...${NC}"
if ! az account show &> /dev/null; then
    echo -e "${RED}✗${NC} Not logged in to Azure CLI"
    echo -e "${YELLOW}Please run: az login${NC}"
    exit 1
fi
echo -e "${GREEN}✓${NC} Azure CLI authenticated"

# Get fresh token
echo ""
echo -e "${BLUE}Test 1: Getting fresh access token${NC}"
echo -e "${BLUE}====================================${NC}"
TOKEN=$(az account get-access-token --resource "api://$APP_ID" 2>&1 | jq -r .accessToken 2>/dev/null)
if [ -z "$TOKEN" ] || [ "$TOKEN" == "null" ]; then
    echo -e "${RED}✗${NC} Failed to get access token"
    echo -e "${YELLOW}Try running: az account clear && az login${NC}"
    exit 1
fi
echo -e "${GREEN}✓${NC} Token acquired (length: ${#TOKEN} chars)"
TOKEN_USER=$(echo "$TOKEN" | cut -d. -f2 | base64 -d 2>/dev/null | jq -r .name 2>/dev/null || echo "Unknown")
echo -e "  User: ${GREEN}${TOKEN_USER}${NC}"

# Test health endpoint
echo ""
echo -e "${BLUE}Test 2: Health endpoint (no auth)${NC}"
echo -e "${BLUE}====================================${NC}"
HEALTH=$(curl -s "$SERVER_URL/health")
if echo "$HEALTH" | jq -e '.status == "healthy"' > /dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Health check passed"
    echo "$HEALTH" | jq .
else
    echo -e "${RED}✗${NC} Health check failed"
    echo "$HEALTH"
fi

# Test agent card endpoint
echo ""
echo -e "${BLUE}Test 3: Agent card endpoint (with auth)${NC}"
echo -e "${BLUE}====================================${NC}"
AGENT_CARD=$(curl -s -H "Authorization: Bearer $TOKEN" "$SERVER_URL/.well-known/agent.json")
if echo "$AGENT_CARD" | jq -e '.name' > /dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Agent card retrieved successfully"
    AGENT_NAME=$(echo "$AGENT_CARD" | jq -r .name)
    AGENT_URL=$(echo "$AGENT_CARD" | jq -r .url)
    echo -e "  Agent: ${GREEN}${AGENT_NAME}${NC}"
    echo -e "  Base URL: ${CYAN}${AGENT_URL}${NC}"
else
    echo -e "${RED}✗${NC} Failed to get agent card"
    echo "$AGENT_CARD"
fi

# Test message send (the critical test for OBO flow)
echo ""
echo -e "${BLUE}Test 4: Message send (OBO flow test)${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}This test verifies:${NC}"
echo -e "  - JWT validation"
echo -e "  - Token extraction"
echo -e "  - OBO token exchange"
echo -e "  - Copilot Studio connection"
echo ""

TEST_MESSAGE='{
  "jsonrpc": "2.0",
  "id": "test-consent-verification",
  "method": "message/send",
  "params": {
    "contextId": "test-'$(date +%s)'",
    "message": {
      "messageId": "msg-'$(date +%s)'",
      "role": "user",
      "parts": [
        {
          "type": "text",
          "text": "Hello! This is a test message to verify the consent setup."
        }
      ]
    }
  }
}'

echo -e "${YELLOW}Sending test message...${NC}"
RESPONSE=$(curl -s -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "$TEST_MESSAGE" \
  "$SERVER_URL/")

# Check response
if echo "$RESPONSE" | jq -e '.error' > /dev/null 2>&1; then
    ERROR_CODE=$(echo "$RESPONSE" | jq -r '.error.code')
    ERROR_MSG=$(echo "$RESPONSE" | jq -r '.error.message')

    if [[ "$ERROR_MSG" == *"invalid_grant"* ]]; then
        echo -e "${RED}✗${NC} OBO token exchange failed - Consent still required"
        echo -e "${YELLOW}Error: $ERROR_MSG${NC}"
        echo ""
        echo -e "${YELLOW}This means:${NC}"
        echo -e "  1. Admin consent was not successfully granted, OR"
        echo -e "  2. Consent hasn't propagated yet (wait 5-10 minutes), OR"
        echo -e "  3. Token cache needs to be cleared"
        echo ""
        echo -e "${YELLOW}Try these steps:${NC}"
        echo -e "  1. Clear token cache: ${GREEN}az account clear && az login${NC}"
        echo -e "  2. Verify consent in Azure Portal (look for green checkmarks)"
        echo -e "  3. Run setup script again: ${GREEN}./setup_consent.sh${NC}"
        echo ""
        exit 1
    else
        echo -e "${RED}✗${NC} Request failed with error"
        echo -e "Error Code: $ERROR_CODE"
        echo -e "Error Message: $ERROR_MSG"
        echo ""
        echo "$RESPONSE" | jq .
        exit 1
    fi
elif echo "$RESPONSE" | jq -e '.result' > /dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Message sent successfully!"
    echo -e "${GREEN}✓${NC} OBO token exchange succeeded!"
    echo -e "${GREEN}✓${NC} Copilot Studio connection working!"
    echo ""
    echo -e "${GREEN}Response:${NC}"
    echo "$RESPONSE" | jq .

    # Get task ID for status check
    TASK_ID=$(echo "$RESPONSE" | jq -r '.result.taskId // .result.task.taskId // empty')
    if [ -n "$TASK_ID" ]; then
        echo ""
        echo -e "${YELLOW}Task ID: ${GREEN}$TASK_ID${NC}"
        echo -e "${YELLOW}You can check the task status with another request if needed${NC}"
    fi
else
    echo -e "${YELLOW}⚠${NC}  Unexpected response format"
    echo "$RESPONSE" | jq . 2>/dev/null || echo "$RESPONSE"
fi

echo ""
echo -e "${BLUE}Test 5: Checking server logs${NC}"
echo -e "${BLUE}====================================${NC}"
if [ -f /tmp/proxy.log ]; then
    echo -e "${YELLOW}Recent log entries:${NC}"
    tail -50 /tmp/proxy.log | grep -E "Successfully authenticated|Extracted token|OBO token exchange successful|Calling Copilot Studio|MCS response" | tail -10

    # Check for OBO success
    if tail -100 /tmp/proxy.log | grep -q "OBO token exchange successful"; then
        echo ""
        echo -e "${GREEN}✓${NC} OBO token exchange is working in logs!"
    elif tail -100 /tmp/proxy.log | grep -q "OBO failed: invalid_grant"; then
        echo ""
        echo -e "${RED}✗${NC} OBO still failing - consent not working yet"
    fi
else
    echo -e "${YELLOW}Log file not found at /tmp/proxy.log${NC}"
    echo -e "${YELLOW}Server might be logging elsewhere${NC}"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Test Suite Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# Summary
if tail -100 /tmp/proxy.log 2>/dev/null | grep -q "OBO token exchange successful"; then
    echo -e "${GREEN}✓ All systems operational!${NC}"
    echo ""
    echo -e "${YELLOW}Next steps:${NC}"
    echo -e "  - Test multi-turn conversations (send multiple messages with same contextId)"
    echo -e "  - Test concurrent requests (different contextIds)"
    echo -e "  - Monitor logs for any errors: ${GREEN}tail -f /tmp/proxy.log${NC}"
    echo ""
elif tail -100 /tmp/proxy.log 2>/dev/null | grep -q "OBO failed: invalid_grant"; then
    echo -e "${YELLOW}⚠ Consent issue persists${NC}"
    echo ""
    echo -e "${YELLOW}Review CONSENT_SETUP_GUIDE.md for troubleshooting${NC}"
    echo -e "  Especially the 'Troubleshooting' section"
    echo ""
else
    echo -e "${YELLOW}Check server logs for details:${NC}"
    echo -e "  ${GREEN}tail -f /tmp/proxy.log${NC}"
fi

echo ""
