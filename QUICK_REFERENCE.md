# Multi-Tenant Hybrid Auth - Quick Reference

## Enable Hybrid Mode

```bash
# In .env
AUTH_MODE=hybrid
ALLOWED_TENANTS=tenant-a,tenant-b,tenant-c
CUSTOMER_CREDENTIALS={"client-1": {"secret": "secret-1", "tenant_id": "tenant-a", "name": "Customer A"}}
```

## Customer Authentication Methods

### Method 1: JWT (User Context)
```bash
# Customer gets token
TOKEN=$(az account get-access-token \
  --tenant CUSTOMER_TENANT_ID \
  --resource api://PARTNER_CLIENT_ID | jq -r .accessToken)

# Call proxy
curl -X POST https://partner-proxy.com/ \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{...A2A request...}'
```

### Method 2: Client Credentials (Service Account)
```bash
curl -X POST https://partner-proxy.com/ \
  -u "client-id:secret" \
  -H "Content-Type: application/json" \
  -d '{...A2A request...}'
```

## Customer Onboarding

1. **Generate consent URL:**
   ```
   https://login.microsoftonline.com/{CUSTOMER_TENANT_ID}/adminconsent?client_id={PARTNER_CLIENT_ID}&redirect_uri=https://partner-proxy.com/consent
   ```

2. **Customer admin grants consent** (visits URL above)

3. **Add tenant to allowlist:**
   ```bash
   ALLOWED_TENANTS=existing,NEW_CUSTOMER_TENANT_ID
   ```

4. **Restart proxy**

## Testing

```bash
# Validate implementation
./validate_implementation.sh

# Test backward compatibility
./test_backward_compat.sh

# Test hybrid auth
./test_hybrid_auth.sh
```

## Key Classes

- `MultiTenantAuthBackend` - Multi-tenant JWT + client credentials auth
- `ServiceAccountUser` - Service account identity model
- `AzureADUser` - JWT user identity model (existing)

## Auth Flow

```
Customer Tenant → Issues JWT/Credentials
              ↓
              Proxy validates
              ↓
              - JWT: Cross-tenant OBO
              - Client creds: Direct token
              ↓
              Copilot Studio
```

## Security

- ✅ Tenant allowlist enforced
- ✅ JWT signature validation per tenant
- ✅ No token persistence
- ✅ Full audit logging
- ✅ Secret validation for service accounts

## Files

- `proxy.py` - Main implementation
- `.env.example` - Config template
- `.env.hybrid.example` - Full example
- `README.md` - Documentation
- `MULTI_TENANT_IMPLEMENTATION.md` - Technical details
- `IMPLEMENTATION_SUMMARY.md` - Complete summary

## Status

✅ Implementation complete
✅ All validation tests passed
✅ Ready for integration testing
