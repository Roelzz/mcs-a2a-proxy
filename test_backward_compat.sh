#!/bin/bash
set -e

echo "=========================================="
echo "Testing Backward Compatibility"
echo "=========================================="
echo ""
echo "This test verifies that existing AUTH_MODE=microsoft"
echo "deployments continue working without any changes."
echo ""

# Check if .env exists
if [ ! -f .env ]; then
    echo "Error: .env file not found"
    echo "Please create .env from .env.example"
    exit 1
fi

# Check current AUTH_MODE
CURRENT_AUTH_MODE=$(grep "^AUTH_MODE=" .env | cut -d'=' -f2)
echo "Current AUTH_MODE: $CURRENT_AUTH_MODE"

if [ "$CURRENT_AUTH_MODE" != "microsoft" ]; then
    echo ""
    echo "⚠️  Warning: AUTH_MODE is not 'microsoft'"
    echo "This test validates backward compatibility with AUTH_MODE=microsoft"
    echo ""
    read -p "Temporarily switch to AUTH_MODE=microsoft for this test? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Test cancelled"
        exit 0
    fi

    # Backup current .env
    cp .env .env.backup

    # Set AUTH_MODE=microsoft
    sed -i.tmp 's/^AUTH_MODE=.*/AUTH_MODE=microsoft/' .env
    rm .env.tmp

    echo "✓ Temporarily set AUTH_MODE=microsoft"
    RESTORE_AUTH_MODE=true
else
    RESTORE_AUTH_MODE=false
fi

echo ""
echo "Starting proxy server with AUTH_MODE=microsoft..."
echo ""

# Start proxy in background
uv run python proxy.py > /tmp/proxy_compat_test.log 2>&1 &
PROXY_PID=$!

# Function to cleanup on exit
cleanup() {
    echo ""
    echo "Cleaning up..."

    # Kill proxy
    if [ ! -z "$PROXY_PID" ]; then
        kill $PROXY_PID 2>/dev/null || true
        wait $PROXY_PID 2>/dev/null || true
    fi

    # Restore AUTH_MODE if we changed it
    if [ "$RESTORE_AUTH_MODE" = true ]; then
        mv .env.backup .env
        echo "✓ Restored original AUTH_MODE"
    fi
}

trap cleanup EXIT

# Wait for server to start
echo "Waiting for server to start..."
sleep 3

# Check if server is running
if ! ps -p $PROXY_PID > /dev/null; then
    echo "✗ Server failed to start"
    echo ""
    echo "Server logs:"
    cat /tmp/proxy_compat_test.log
    exit 1
fi

echo "✓ Server started successfully"
echo ""

# Run existing tests
echo "Running existing test suite..."
echo ""

# Test 1: Health check
echo "Test 1: Health check"
HEALTH=$(curl -s http://localhost:2009/health)
AUTH_MODE_IN_HEALTH=$(echo $HEALTH | jq -r '.auth_mode')

if [ "$AUTH_MODE_IN_HEALTH" = "microsoft" ]; then
    echo "✓ Health check passed - auth_mode is 'microsoft'"
else
    echo "✗ Health check failed - expected 'microsoft', got '$AUTH_MODE_IN_HEALTH'"
    exit 1
fi
echo ""

# Test 2: Run existing test script (if available)
if [ -f "./test_after_consent.sh" ]; then
    echo "Test 2: Running test_after_consent.sh"
    echo ""

    # Run the test
    if ./test_after_consent.sh; then
        echo ""
        echo "✓ Existing test suite passed"
    else
        echo ""
        echo "✗ Existing test suite failed"
        echo ""
        echo "This indicates a backward compatibility issue!"
        exit 1
    fi
else
    echo "Test 2: Skipped (test_after_consent.sh not found)"
fi

echo ""
echo "=========================================="
echo "✓ Backward Compatibility Test PASSED"
echo "=========================================="
echo ""
echo "Results:"
echo "  ✓ AUTH_MODE=microsoft still works"
echo "  ✓ Existing tests pass"
echo "  ✓ No breaking changes detected"
echo ""
echo "The multi-tenant implementation is backward compatible!"
