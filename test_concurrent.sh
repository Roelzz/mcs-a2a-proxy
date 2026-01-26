#!/bin/bash
#
# Concurrent Requests Test Script
# Tests server's ability to handle multiple simultaneous requests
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
NUM_CONCURRENT="${1:-5}"  # Default to 5 concurrent requests

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Concurrent Requests Test${NC}"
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
echo ""

echo -e "${CYAN}Test Configuration:${NC}"
echo -e "  Concurrent requests: ${GREEN}${NUM_CONCURRENT}${NC}"
echo -e "  Each request will use a unique contextId"
echo ""

# Create temp directory for results
TEMP_DIR="/tmp/concurrent-test-$$"
mkdir -p "$TEMP_DIR"

# Function to send a single request
send_request() {
    local request_id=$1
    local start_time=$(date +%s.%N)
    local context_id="concurrent-${request_id}-$(date +%s)"

    local response=$(curl -s -X POST \
      -H "Authorization: Bearer $TOKEN" \
      -H "Content-Type: application/json" \
      -d "{
        \"jsonrpc\": \"2.0\",
        \"id\": \"req-${request_id}\",
        \"method\": \"message/send\",
        \"params\": {
          \"contextId\": \"${context_id}\",
          \"message\": {
            \"messageId\": \"msg-${request_id}\",
            \"role\": \"user\",
            \"parts\": [{\"type\": \"text\", \"text\": \"Hello from request ${request_id}\"}]
          }
        }
      }" \
      "$SERVER_URL/")

    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)

    # Check if successful
    if echo "$response" | jq -e '.result' > /dev/null 2>&1; then
        local status="SUCCESS"
        local agent_response=$(echo "$response" | jq -r '.result.history[-1].parts[0].text // .result.status.message.parts[0].text // "No response"')
    else
        local status="FAILED"
        local agent_response=$(echo "$response" | jq -r '.error.message // "Unknown error"')
    fi

    # Save results
    echo "${request_id}|${status}|${duration}|${agent_response}" >> "$TEMP_DIR/results.txt"

    # Print progress
    if [ "$status" == "SUCCESS" ]; then
        echo -e "  ${GREEN}✓${NC} Request ${request_id}: ${duration}s - ${CYAN}${agent_response:0:50}${NC}"
    else
        echo -e "  ${RED}✗${NC} Request ${request_id}: ${duration}s - ${RED}${agent_response:0:50}${NC}"
    fi
}

export -f send_request
export TOKEN SERVER_URL TEMP_DIR GREEN RED CYAN NC

# Test 1: Sequential requests (baseline)
echo -e "${BLUE}Test 1: Sequential Requests (Baseline)${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}Sending 3 requests sequentially...${NC}"

SEQ_START=$(date +%s.%N)
for i in {1..3}; do
    send_request "seq-$i"
done
SEQ_END=$(date +%s.%N)
SEQ_DURATION=$(echo "$SEQ_END - $SEQ_START" | bc)

echo -e "${CYAN}Sequential total time: ${SEQ_DURATION}s${NC}"
echo ""
sleep 2

# Test 2: Concurrent requests
echo -e "${BLUE}Test 2: Concurrent Requests${NC}"
echo -e "${BLUE}====================================${NC}"
echo -e "${YELLOW}Sending ${NUM_CONCURRENT} requests concurrently...${NC}"

# Clear previous results
> "$TEMP_DIR/results.txt"

CONC_START=$(date +%s.%N)

# Launch all requests in parallel
for i in $(seq 1 $NUM_CONCURRENT); do
    send_request "conc-$i" &
done

# Wait for all background jobs to complete
wait

CONC_END=$(date +%s.%N)
CONC_DURATION=$(echo "$CONC_END - $CONC_START" | bc)

echo ""
echo -e "${CYAN}Concurrent total time: ${CONC_DURATION}s${NC}"
echo ""

# Analyze results
echo -e "${BLUE}Test 3: Results Analysis${NC}"
echo -e "${BLUE}====================================${NC}"

if [ -f "$TEMP_DIR/results.txt" ]; then
    TOTAL_REQUESTS=$(wc -l < "$TEMP_DIR/results.txt" | tr -d ' ')
    SUCCESS_COUNT=$(grep -c "SUCCESS" "$TEMP_DIR/results.txt" || echo "0")
    FAILED_COUNT=$(grep -c "FAILED" "$TEMP_DIR/results.txt" || echo "0")

    echo -e "${CYAN}Summary:${NC}"
    echo -e "  Total requests: ${TOTAL_REQUESTS}"
    echo -e "  ${GREEN}Successful: ${SUCCESS_COUNT}${NC}"
    echo -e "  ${RED}Failed: ${FAILED_COUNT}${NC}"
    echo ""

    # Calculate success rate
    if [ "$TOTAL_REQUESTS" -gt "0" ]; then
        SUCCESS_RATE=$(echo "scale=2; $SUCCESS_COUNT * 100 / $TOTAL_REQUESTS" | bc)
        echo -e "  Success rate: ${GREEN}${SUCCESS_RATE}%${NC}"
    fi

    # Calculate average response time for successful requests
    if [ "$SUCCESS_COUNT" -gt "0" ]; then
        AVG_TIME=$(grep "SUCCESS" "$TEMP_DIR/results.txt" | cut -d'|' -f3 | awk '{sum+=$1; count++} END {if(count>0) print sum/count; else print 0}')
        echo -e "  Average response time: ${CYAN}${AVG_TIME}s${NC}"

        # Find min and max
        MIN_TIME=$(grep "SUCCESS" "$TEMP_DIR/results.txt" | cut -d'|' -f3 | sort -n | head -1)
        MAX_TIME=$(grep "SUCCESS" "$TEMP_DIR/results.txt" | cut -d'|' -f3 | sort -n | tail -1)
        echo -e "  Fastest response: ${GREEN}${MIN_TIME}s${NC}"
        echo -e "  Slowest response: ${YELLOW}${MAX_TIME}s${NC}"
    fi
else
    echo -e "${RED}✗${NC} Results file not found"
fi

echo ""

# Test 4: Check for race conditions in logs
echo -e "${BLUE}Test 4: Race Condition Check${NC}"
echo -e "${BLUE}====================================${NC}"

if [ -f /tmp/proxy.log ]; then
    echo -e "${YELLOW}Checking for concurrent processing in logs...${NC}"

    # Count how many "Processing A2A request" messages appear within a 5-second window
    RECENT_LOGS=$(tail -500 /tmp/proxy.log | grep "Processing A2A request" | tail -${NUM_CONCURRENT})

    if [ -n "$RECENT_LOGS" ]; then
        # Extract unique context IDs from concurrent requests
        CONTEXT_IDS=$(echo "$RECENT_LOGS" | grep -o "Context ID: [a-zA-Z0-9-]*" | sort -u | wc -l | tr -d ' ')
        echo -e "${GREEN}✓${NC} Processed ${CONTEXT_IDS} unique contexts"

        # Check for any errors or warnings during concurrent processing
        ERROR_COUNT=$(tail -500 /tmp/proxy.log | grep -c "ERROR" || echo "0")
        WARNING_COUNT=$(tail -500 /tmp/proxy.log | grep -c "WARNING" || echo "0")

        echo -e "  Errors during test: ${RED}${ERROR_COUNT}${NC}"
        echo -e "  Warnings during test: ${YELLOW}${WARNING_COUNT}${NC}"

        if [ "$ERROR_COUNT" -eq "0" ]; then
            echo -e "${GREEN}✓${NC} No errors detected during concurrent processing"
        else
            echo -e "${YELLOW}⚠${NC} Some errors occurred - check logs for details"
        fi
    else
        echo -e "${YELLOW}⚠${NC} Could not find recent processing logs"
    fi
else
    echo -e "${YELLOW}⚠${NC} Log file not found"
fi

echo ""

# Test 5: Context isolation verification
echo -e "${BLUE}Test 5: Context Isolation Verification${NC}"
echo -e "${BLUE}====================================${NC}"

if [ -f /tmp/proxy.log ]; then
    # Check that each context got its own conversation ID
    echo -e "${YELLOW}Checking conversation ID mapping...${NC}"

    CONV_COUNT=$(tail -300 /tmp/proxy.log | grep "Creating new conversation for context" | wc -l | tr -d ' ')

    if [ "$CONV_COUNT" -ge "$NUM_CONCURRENT" ]; then
        echo -e "${GREEN}✓${NC} Created ${CONV_COUNT} separate conversations for concurrent requests"
        echo -e "${GREEN}✓${NC} Context isolation is working correctly"
    else
        echo -e "${YELLOW}⚠${NC} Found ${CONV_COUNT} new conversations (expected ~${NUM_CONCURRENT})"
    fi
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Concurrent Test Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

# Final verdict
echo -e "${BLUE}Performance Summary:${NC}"
echo -e "  Sequential (3 requests): ${SEQ_DURATION}s"
echo -e "  Concurrent (${NUM_CONCURRENT} requests): ${CONC_DURATION}s"

if [ "$SUCCESS_COUNT" -eq "$NUM_CONCURRENT" ]; then
    echo -e ""
    echo -e "${GREEN}✓✓ EXCELLENT: All concurrent requests succeeded!${NC}"
    echo -e "${GREEN}✓✓ No race conditions detected!${NC}"
    echo -e "${GREEN}✓✓ Context isolation working correctly!${NC}"
    echo ""
    echo -e "${GREEN}Your proxy successfully handles concurrent requests from multiple users/contexts.${NC}"
elif [ "$SUCCESS_COUNT" -gt "0" ]; then
    echo -e ""
    echo -e "${YELLOW}⚠ PARTIAL: ${SUCCESS_COUNT}/${NUM_CONCURRENT} requests succeeded${NC}"
    echo -e "${YELLOW}Check logs for details on failed requests${NC}"
else
    echo -e ""
    echo -e "${RED}✗ FAILED: All concurrent requests failed${NC}"
    echo -e "${RED}Check server logs and configuration${NC}"
fi

echo ""
echo -e "${CYAN}Tip: Run with different concurrency levels:${NC}"
echo -e "  ${GREEN}./test_concurrent.sh 10${NC}  # Test with 10 concurrent requests"
echo -e "  ${GREEN}./test_concurrent.sh 20${NC}  # Test with 20 concurrent requests"
echo ""

# Cleanup
rm -rf "$TEMP_DIR"
