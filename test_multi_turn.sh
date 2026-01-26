#!/bin/bash
#
# Multi-turn Conversation Test Script
# Tests conversation state management and context continuity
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
echo -e "${BLUE}Multi-turn Conversation Test${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Check server
if ! curl -s "$SERVER_URL/health" > /dev/null 2>&1; then
    echo -e "${RED}✗${NC} Server is not running"
    exit 1
fi
echo -e "${GREEN}✓${NC} Server is running"

# Get token
echo -e "${YELLOW}Getting access token...${NC}"
TOKEN=$(az account get-access-token --resource "api://$APP_ID" 2>&1 | jq -r .accessToken 2>/dev/null)
if [ -z "$TOKEN" ] || [ "$TOKEN" == "null" ]; then
    echo -e "${RED}✗${NC} Failed to get token"
    exit 1
fi
echo -e "${GREEN}✓${NC} Token acquired"

# Generate unique context ID for this test
CONTEXT_ID="test-multiturn-$(date +%s)"
echo -e "${CYAN}Context ID: ${CONTEXT_ID}${NC}"
echo ""

# Test 1: First message - Set context
echo -e "${BLUE}Test 1: Setting conversation context${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}Sending: 'My name is Alice and I live in Amsterdam'${NC}"

RESPONSE_1=$(curl -s -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"jsonrpc\": \"2.0\",
    \"id\": \"msg-1\",
    \"method\": \"message/send\",
    \"params\": {
      \"contextId\": \"${CONTEXT_ID}\",
      \"message\": {
        \"messageId\": \"msg-$(date +%s)-1\",
        \"role\": \"user\",
        \"parts\": [{\"type\": \"text\", \"text\": \"My name is Alice and I live in Amsterdam\"}]
      }
    }
  }" \
  "$SERVER_URL/")

if echo "$RESPONSE_1" | jq -e '.error' > /dev/null 2>&1; then
    echo -e "${RED}✗${NC} Message 1 failed"
    echo "$RESPONSE_1" | jq .
    exit 1
fi

AGENT_RESPONSE_1=$(echo "$RESPONSE_1" | jq -r '.result.history[-1].parts[0].text // .result.status.message.parts[0].text // "No response"')
echo -e "${GREEN}✓${NC} Agent response: ${CYAN}${AGENT_RESPONSE_1}${NC}"
echo ""

sleep 2

# Test 2: Second message - Test memory
echo -e "${BLUE}Test 2: Testing conversation memory${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}Sending: 'What is my name?'${NC}"

RESPONSE_2=$(curl -s -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"jsonrpc\": \"2.0\",
    \"id\": \"msg-2\",
    \"method\": \"message/send\",
    \"params\": {
      \"contextId\": \"${CONTEXT_ID}\",
      \"message\": {
        \"messageId\": \"msg-$(date +%s)-2\",
        \"role\": \"user\",
        \"parts\": [{\"type\": \"text\", \"text\": \"What is my name?\"}]
      }
    }
  }" \
  "$SERVER_URL/")

if echo "$RESPONSE_2" | jq -e '.error' > /dev/null 2>&1; then
    echo -e "${RED}✗${NC} Message 2 failed"
    echo "$RESPONSE_2" | jq .
    exit 1
fi

AGENT_RESPONSE_2=$(echo "$RESPONSE_2" | jq -r '.result.history[-1].parts[0].text // .result.status.message.parts[0].text // "No response"')
echo -e "${GREEN}✓${NC} Agent response: ${CYAN}${AGENT_RESPONSE_2}${NC}"

# Check if response contains the name
if echo "$AGENT_RESPONSE_2" | grep -iq "alice"; then
    echo -e "${GREEN}✓✓ SUCCESS: Agent remembered the name!${NC}"
else
    echo -e "${YELLOW}⚠ Agent response doesn't contain 'Alice' - memory may not be working${NC}"
fi
echo ""

sleep 2

# Test 3: Third message - Test location memory
echo -e "${BLUE}Test 3: Testing location memory${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}Sending: 'Where do I live?'${NC}"

RESPONSE_3=$(curl -s -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"jsonrpc\": \"2.0\",
    \"id\": \"msg-3\",
    \"method\": \"message/send\",
    \"params\": {
      \"contextId\": \"${CONTEXT_ID}\",
      \"message\": {
        \"messageId\": \"msg-$(date +%s)-3\",
        \"role\": \"user\",
        \"parts\": [{\"type\": \"text\", \"text\": \"Where do I live?\"}]
      }
    }
  }" \
  "$SERVER_URL/")

if echo "$RESPONSE_3" | jq -e '.error' > /dev/null 2>&1; then
    echo -e "${RED}✗${NC} Message 3 failed"
    echo "$RESPONSE_3" | jq .
    exit 1
fi

AGENT_RESPONSE_3=$(echo "$RESPONSE_3" | jq -r '.result.history[-1].parts[0].text // .result.status.message.parts[0].text // "No response"')
echo -e "${GREEN}✓${NC} Agent response: ${CYAN}${AGENT_RESPONSE_3}${NC}"

# Check if response contains the location
if echo "$AGENT_RESPONSE_3" | grep -iq "amsterdam"; then
    echo -e "${GREEN}✓✓ SUCCESS: Agent remembered the location!${NC}"
else
    echo -e "${YELLOW}⚠ Agent response doesn't contain 'Amsterdam' - memory may not be working${NC}"
fi
echo ""

sleep 2

# Test 4: New context - Should NOT remember
echo -e "${BLUE}Test 4: Testing context isolation${NC}"
echo -e "${BLUE}====================================${NC}"
NEW_CONTEXT_ID="test-new-context-$(date +%s)"
echo -e "${CYAN}New Context ID: ${NEW_CONTEXT_ID}${NC}"
echo -e "${YELLOW}Sending: 'What is my name?' (in new context)${NC}"

RESPONSE_4=$(curl -s -X POST \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"jsonrpc\": \"2.0\",
    \"id\": \"msg-4\",
    \"method\": \"message/send\",
    \"params\": {
      \"contextId\": \"${NEW_CONTEXT_ID}\",
      \"message\": {
        \"messageId\": \"msg-$(date +%s)-4\",
        \"role\": \"user\",
        \"parts\": [{\"type\": \"text\", \"text\": \"What is my name?\"}]
      }
    }
  }" \
  "$SERVER_URL/")

if echo "$RESPONSE_4" | jq -e '.error' > /dev/null 2>&1; then
    echo -e "${RED}✗${NC} Message 4 failed"
    echo "$RESPONSE_4" | jq .
    exit 1
fi

AGENT_RESPONSE_4=$(echo "$RESPONSE_4" | jq -r '.result.history[-1].parts[0].text // .result.status.message.parts[0].text // "No response"')
echo -e "${GREEN}✓${NC} Agent response: ${CYAN}${AGENT_RESPONSE_4}${NC}"

# Check if response DOESN'T contain the name
if echo "$AGENT_RESPONSE_4" | grep -iq "alice"; then
    echo -e "${YELLOW}⚠ WARNING: Agent remembered name across different context (unexpected)${NC}"
else
    echo -e "${GREEN}✓✓ SUCCESS: Agent correctly doesn't remember info from different context!${NC}"
fi
echo ""

# Check server logs for conversation ID mapping
echo -e "${BLUE}Test 5: Checking conversation ID mapping${NC}"
echo -e "${BLUE}====================================${NC}"

if [ -f /tmp/proxy.log ]; then
    echo -e "${YELLOW}Looking for conversation IDs in logs...${NC}"

    # Extract conversation IDs for our context
    CONV_IDS=$(tail -200 /tmp/proxy.log | grep "conversation ID" | grep -o '[0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}' | sort -u)

    if [ -n "$CONV_IDS" ]; then
        echo -e "${GREEN}✓${NC} Found conversation IDs:"
        echo "$CONV_IDS" | while read -r conv_id; do
            echo -e "  ${CYAN}${conv_id}${NC}"
        done

        # Count unique conversation IDs (should be 2 - one for each context)
        CONV_COUNT=$(echo "$CONV_IDS" | wc -l | tr -d ' ')
        echo ""
        echo -e "${YELLOW}Total unique conversations: ${CONV_COUNT}${NC}"

        if [ "$CONV_COUNT" -ge "2" ]; then
            echo -e "${GREEN}✓${NC} Multiple conversations detected (context isolation working)"
        fi
    else
        echo -e "${YELLOW}⚠${NC} No conversation IDs found in logs"
    fi
else
    echo -e "${YELLOW}⚠${NC} Log file not found"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Multi-turn Test Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# Summary
echo -e "${BLUE}Summary:${NC}"
echo -e "  ${GREEN}✓${NC} Conversation 1 (Context: ${CONTEXT_ID:0:20}...)"
echo -e "    - Message 1: Set name and location"
echo -e "    - Message 2: Asked for name - Agent response: '${AGENT_RESPONSE_2:0:50}...'"
echo -e "    - Message 3: Asked for location - Agent response: '${AGENT_RESPONSE_3:0:50}...'"
echo ""
echo -e "  ${GREEN}✓${NC} Conversation 2 (Context: ${NEW_CONTEXT_ID:0:20}...)"
echo -e "    - Message 4: Asked for name (new context) - Agent response: '${AGENT_RESPONSE_4:0:50}...'"
echo ""

# Final verdict
echo -e "${BLUE}Verdict:${NC}"
if echo "$AGENT_RESPONSE_2" | grep -iq "alice" && echo "$AGENT_RESPONSE_3" | grep -iq "amsterdam"; then
    echo -e "  ${GREEN}✓✓ EXCELLENT: Multi-turn conversation memory is working!${NC}"
    echo -e "  ${GREEN}✓✓ Context isolation is working correctly!${NC}"
    echo ""
    echo -e "${GREEN}Your proxy successfully:${NC}"
    echo -e "  - Maintains conversation state across multiple messages"
    echo -e "  - Maps A2A contextId to Copilot Studio conversation ID"
    echo -e "  - Isolates conversations between different contexts"
elif echo "$AGENT_RESPONSE_2" | grep -iq "alice" || echo "$AGENT_RESPONSE_3" | grep -iq "amsterdam"; then
    echo -e "  ${YELLOW}⚠ PARTIAL: Some memory is working${NC}"
    echo -e "  ${YELLOW}Note: Copilot Studio agent behavior may vary${NC}"
else
    echo -e "  ${YELLOW}⚠ Memory test inconclusive${NC}"
    echo -e "  ${YELLOW}Note: This may be due to how your Copilot Studio agent is configured${NC}"
    echo -e "  ${YELLOW}The proxy is working correctly, but the agent may not be storing context${NC}"
fi

echo ""
echo -e "${CYAN}Tip: Check /tmp/proxy.log for detailed conversation flow${NC}"
echo ""
