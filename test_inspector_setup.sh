#!/bin/bash
#
# A2A Inspector Setup Helper
# Tests connectivity and provides configuration details
#

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# Load configuration from .env
if [ -f .env ]; then
    export $(grep -v '^#' .env | grep -E '^(PORT|AZURE_AD_CLIENT_ID)=' | xargs)
fi

APP_ID="${AZURE_AD_CLIENT_ID:-1e5ee70f-eb2f-42c7-ab71-3874b43a02ca}"
PORT="${PORT:-2009}"
SERVER_URL="http://localhost:${PORT}"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}A2A Inspector Setup Helper${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Step 1: Check server
echo -e "${YELLOW}Step 1: Checking if server is running...${NC}"
if curl -s "$SERVER_URL/health" > /dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Server is running on $SERVER_URL"

    # Show server info
    HEALTH=$(curl -s "$SERVER_URL/health")
    AUTH_MODE=$(echo "$HEALTH" | jq -r .auth_mode)
    echo -e "  Auth mode: ${CYAN}${AUTH_MODE}${NC}"
else
    echo -e "${RED}✗${NC} Server is not running!"
    echo ""
    echo -e "${YELLOW}Start the server:${NC}"
    echo -e "  ${GREEN}uv run python3 proxy.py${NC}"
    exit 1
fi

echo ""

# Step 2: Check agent card endpoints
echo -e "${YELLOW}Step 2: Checking agent card endpoints...${NC}"

# Try without auth
AGENT_CARD_1=$(curl -s -o /dev/null -w "%{http_code}" "$SERVER_URL/.well-known/agent.json")
AGENT_CARD_2=$(curl -s -o /dev/null -w "%{http_code}" "$SERVER_URL/.well-known/agent-card.json")

if [ "$AGENT_CARD_1" == "200" ]; then
    echo -e "${GREEN}✓${NC} /.well-known/agent.json - ${GREEN}200 OK (no auth required)${NC}"
    AGENT_CARD_URL="$SERVER_URL/.well-known/agent.json"
    NEEDS_AUTH=false
elif [ "$AGENT_CARD_1" == "401" ]; then
    echo -e "${YELLOW}⚠${NC} /.well-known/agent.json - 401 Unauthorized (auth required)"
    AGENT_CARD_URL="$SERVER_URL/.well-known/agent.json"
    NEEDS_AUTH=true
else
    echo -e "${RED}✗${NC} /.well-known/agent.json - $AGENT_CARD_1"
fi

if [ "$AGENT_CARD_2" == "200" ]; then
    echo -e "${GREEN}✓${NC} /.well-known/agent-card.json - ${GREEN}200 OK (no auth required)${NC}"
    AGENT_CARD_URL="$SERVER_URL/.well-known/agent-card.json"
    NEEDS_AUTH=false
elif [ "$AGENT_CARD_2" == "401" ]; then
    echo -e "${YELLOW}⚠${NC} /.well-known/agent-card.json - 401 Unauthorized (auth required)"
    AGENT_CARD_URL="$SERVER_URL/.well-known/agent-card.json"
    NEEDS_AUTH=true
fi

echo ""

# Step 3: Get token
echo -e "${YELLOW}Step 3: Getting bearer token...${NC}"
TOKEN=$(az account get-access-token --resource "api://${APP_ID}" 2>&1 | jq -r .accessToken 2>/dev/null)

if [ -z "$TOKEN" ] || [ "$TOKEN" == "null" ]; then
    echo -e "${RED}✗${NC} Failed to get token"
    echo ""
    echo -e "${YELLOW}Make sure you're logged in:${NC}"
    echo -e "  ${GREEN}az login${NC}"
    exit 1
fi

echo -e "${GREEN}✓${NC} Token acquired"
TOKEN_EXPIRY=$(az account get-access-token --resource "api://${APP_ID}" | jq -r .expiresOn)
echo -e "  Expires: ${CYAN}${TOKEN_EXPIRY}${NC}"

echo ""

# Step 4: Test with auth
if [ "$NEEDS_AUTH" = true ]; then
    echo -e "${YELLOW}Step 4: Testing agent card with authentication...${NC}"
    RESPONSE=$(curl -s -H "Authorization: Bearer $TOKEN" "$AGENT_CARD_URL")

    if echo "$RESPONSE" | jq -e '.name' > /dev/null 2>&1; then
        AGENT_NAME=$(echo "$RESPONSE" | jq -r .name)
        echo -e "${GREEN}✓${NC} Agent card retrieved: ${CYAN}${AGENT_NAME}${NC}"
    else
        echo -e "${RED}✗${NC} Failed to get agent card"
        echo "$RESPONSE" | jq . 2>/dev/null || echo "$RESPONSE"
        exit 1
    fi
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Configuration for A2A Inspector${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# Get agent card URL from the actual agent card JSON
AGENT_CARD_JSON=$(curl -s "$AGENT_CARD_URL" 2>/dev/null || curl -s -H "Authorization: Bearer $TOKEN" "$AGENT_CARD_URL" 2>/dev/null)
AGENT_BASE_URL=$(echo "$AGENT_CARD_JSON" | jq -r '.url' 2>/dev/null)

# Configuration instructions
echo -e "${CYAN}Server Configuration:${NC}"
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo -e "${BLUE}Test Endpoint (localhost):${NC}"
echo -e "  $SERVER_URL"
echo ""
if [ -n "$AGENT_BASE_URL" ] && [ "$AGENT_BASE_URL" != "null" ]; then
    echo -e "${BLUE}Agent Base URL (from agent card):${NC}"
    echo -e "  ${CYAN}$AGENT_BASE_URL${NC}"
    if [[ "$AGENT_BASE_URL" == *"localhost"* ]]; then
        echo -e "  ${YELLOW}⚠ Using localhost - update BASE_URL in .env for external access${NC}"
    fi
    echo ""
fi
echo ""

if [ "$NEEDS_AUTH" = true ]; then
    echo -e "${BLUE}Authentication:${NC}"
    echo -e "  ${YELLOW}⚠ This server requires authentication${NC}"
    echo ""
    echo -e "${BLUE}Option 1 - Custom Headers (Recommended):${NC}"
    echo -e "  In A2A Inspector, add custom header:"
    echo -e "    Header Name:  ${GREEN}Authorization${NC}"
    echo -e "    Header Value: ${GREEN}Bearer $TOKEN${NC}"
    echo ""
    echo -e "${BLUE}Option 2 - Authorization Field:${NC}"
    echo -e "  Some inspectors have a dedicated 'Authorization' or 'Bearer Token' field"
    echo -e "  Enter: ${GREEN}$TOKEN${NC}"
    echo -e "  (without 'Bearer ' prefix if there's a separate field)"
    echo ""
else
    echo -e "${BLUE}Authentication:${NC}"
    echo -e "  ${GREEN}✓ No authentication required${NC}"
    echo ""
fi

echo -e "${BLUE}Agent Card URL:${NC}"
echo -e "  $AGENT_CARD_URL"
echo ""
echo -e "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

echo ""
echo -e "${CYAN}Copy this token for the inspector:${NC}"
echo -e "${GREEN}$TOKEN${NC}"
echo ""

echo -e "${YELLOW}Quick Test:${NC}"
echo -e "You can test with curl:"
echo ""
if [ "$NEEDS_AUTH" = true ]; then
    echo -e "${GREEN}curl -H \"Authorization: Bearer \$TOKEN\" $AGENT_CARD_URL${NC}"
else
    echo -e "${GREEN}curl $AGENT_CARD_URL${NC}"
fi
echo ""

# Save token to file for easy access
echo "$TOKEN" > /tmp/a2a_inspector_token.txt
echo -e "${CYAN}Token also saved to: /tmp/a2a_inspector_token.txt${NC}"
echo ""
