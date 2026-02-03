#!/bin/bash

echo "=========================================="
echo "Validating Multi-Tenant Implementation"
echo "=========================================="
echo ""

PASSED=0
FAILED=0

# Test 1: Check if ServiceAccountUser class exists
echo -n "Test 1: ServiceAccountUser class exists... "
if grep -q "class ServiceAccountUser" proxy.py; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 2: Check if MultiTenantAuthBackend class exists
echo -n "Test 2: MultiTenantAuthBackend class exists... "
if grep -q "class MultiTenantAuthBackend" proxy.py; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 3: Check if hybrid auth mode is registered
echo -n "Test 3: Hybrid auth mode registration... "
if grep -q 'elif auth_mode == "hybrid"' proxy.py; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 4: Check if user_claims parameter added to exchange_token_for_mcs
echo -n "Test 4: Cross-tenant OBO support... "
if grep -q "user_claims: dict = None" proxy.py; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 5: Check if ALLOWED_TENANTS documented in .env.example
echo -n "Test 5: ALLOWED_TENANTS in .env.example... "
if grep -q "ALLOWED_TENANTS" .env.example; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 6: Check if CUSTOMER_CREDENTIALS documented in .env.example
echo -n "Test 6: CUSTOMER_CREDENTIALS in .env.example... "
if grep -q "CUSTOMER_CREDENTIALS" .env.example; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 7: Check if README updated with multi-tenant section
echo -n "Test 7: README multi-tenant documentation... "
if grep -q "Multi-Tenant Deployment" README.md; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 8: Check if .env.hybrid.example exists
echo -n "Test 8: Hybrid configuration example... "
if [ -f .env.hybrid.example ]; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 9: Check if test_hybrid_auth.sh exists
echo -n "Test 9: Hybrid auth test script... "
if [ -f test_hybrid_auth.sh ] && [ -x test_hybrid_auth.sh ]; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 10: Check if test_backward_compat.sh exists
echo -n "Test 10: Backward compatibility test... "
if [ -f test_backward_compat.sh ] && [ -x test_backward_compat.sh ]; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 11: Python syntax check
echo -n "Test 11: Python syntax validation... "
if python3 -m py_compile proxy.py 2>/dev/null; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

# Test 12: Check base64 import (required for Basic auth)
echo -n "Test 12: Base64 import for Basic auth... "
if grep -q "import base64" proxy.py; then
    echo "✓ PASS"
    ((PASSED++))
else
    echo "✗ FAIL"
    ((FAILED++))
fi

echo ""
echo "=========================================="
echo "Results: $PASSED passed, $FAILED failed"
echo "=========================================="

if [ $FAILED -eq 0 ]; then
    echo "✓ All validation tests passed!"
    echo ""
    echo "Implementation is complete and ready for testing."
    exit 0
else
    echo "✗ Some validation tests failed"
    exit 1
fi
