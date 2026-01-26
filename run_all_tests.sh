#!/bin/bash
# Unified test runner for MCS Proxy A2A Server
# Runs all test scripts in sequence with clear output

set -e  # Exit on first error

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored status
print_status() {
    local color=$1
    local message=$2
    echo -e "${color}${message}${NC}"
}

# Function to run a test script
run_test() {
    local script=$1
    local description=$2

    echo ""
    print_status "$BLUE" "=========================================="
    print_status "$BLUE" "Running: $description"
    print_status "$BLUE" "=========================================="
    echo ""

    if [ ! -f "$script" ]; then
        print_status "$RED" "✗ Script not found: $script"
        return 1
    fi

    if bash "$script"; then
        print_status "$GREEN" "✓ $description: PASSED"
        return 0
    else
        print_status "$RED" "✗ $description: FAILED"
        return 1
    fi
}

# Main test execution
main() {
    print_status "$YELLOW" "=========================================="
    print_status "$YELLOW" "MCS Proxy A2A Server - Full Test Suite"
    print_status "$YELLOW" "=========================================="

    # Load PORT from .env file
    if [ -f .env ]; then
        PORT=$(grep -E "^PORT=" .env | cut -d'=' -f2)
    fi
    PORT=${PORT:-2009}  # Default to 2009 if not set

    # Check if server is running
    if ! curl -s "http://localhost:${PORT}/health" > /dev/null 2>&1; then
        print_status "$RED" "Error: Server is not running on port ${PORT}"
        print_status "$YELLOW" "Start the server with: uv run python3 proxy.py"
        exit 1
    fi

    print_status "$GREEN" "✓ Server is running"

    # Track results
    PASSED=0
    FAILED=0
    TOTAL=0

    # Run tests in sequence
    tests=(
        "./setup_consent.sh:Azure AD Consent Setup"
        "./test_after_consent.sh:Basic Functionality Tests"
        "./test_multi_turn.sh:Multi-turn Conversation Tests"
        "./test_concurrent.sh:Concurrent Request Tests"
        "./test_inspector_setup.sh:Inspector Setup Tests"
    )

    for test_entry in "${tests[@]}"; do
        script="${test_entry%%:*}"
        description="${test_entry#*:}"
        TOTAL=$((TOTAL + 1))

        if run_test "$script" "$description"; then
            PASSED=$((PASSED + 1))
        else
            FAILED=$((FAILED + 1))
        fi
    done

    # Print summary
    echo ""
    print_status "$BLUE" "=========================================="
    print_status "$BLUE" "Test Summary"
    print_status "$BLUE" "=========================================="
    print_status "$GREEN" "Passed: $PASSED / $TOTAL"

    if [ $FAILED -gt 0 ]; then
        print_status "$RED" "Failed: $FAILED / $TOTAL"
        echo ""
        print_status "$RED" "Some tests failed. Check the output above for details."
        exit 1
    else
        echo ""
        print_status "$GREEN" "All tests passed! ✓"
        exit 0
    fi
}

# Run main function
main
