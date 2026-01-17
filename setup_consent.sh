#!/bin/bash
#
# Azure AD API Permission Consent Setup Script
# This script automates the process of adding Power Platform API permission
# and granting admin consent for the MCS Proxy A2A Server
#

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
APP_ID="1e5ee70f-eb2f-42c7-ab71-3874b43a02ca"
TENANT_ID="efb073bb-283b-4757-a252-22af963721bc"
POWER_PLATFORM_API_ID="8578e004-a5c6-46e7-913e-12f58912df43"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Azure AD API Permission Setup${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""
echo -e "App ID: ${GREEN}${APP_ID}${NC}"
echo -e "Tenant ID: ${GREEN}${TENANT_ID}${NC}"
echo -e "API: ${GREEN}Power Platform (${POWER_PLATFORM_API_ID})${NC}"
echo ""

# Check if Azure CLI is installed
if ! command -v az &> /dev/null; then
    echo -e "${RED}Error: Azure CLI is not installed${NC}"
    echo "Please install it from: https://docs.microsoft.com/en-us/cli/azure/install-azure-cli"
    exit 1
fi

echo -e "${GREEN}✓${NC} Azure CLI is installed"

# Check if logged in
echo ""
echo -e "${YELLOW}Checking Azure CLI login status...${NC}"
if ! az account show &> /dev/null; then
    echo -e "${YELLOW}Not logged in. Starting login process...${NC}"
    az login --tenant "$TENANT_ID"
else
    echo -e "${GREEN}✓${NC} Already logged in to Azure"
    CURRENT_TENANT=$(az account show --query tenantId -o tsv)
    if [ "$CURRENT_TENANT" != "$TENANT_ID" ]; then
        echo -e "${YELLOW}Warning: Logged in to tenant $CURRENT_TENANT${NC}"
        echo -e "${YELLOW}Expected tenant: $TENANT_ID${NC}"
        echo -e "${YELLOW}Switching tenant...${NC}"
        az login --tenant "$TENANT_ID"
    fi
fi

echo ""
echo -e "${BLUE}Step 1: Checking Power Platform service principal${NC}"
echo -e "${BLUE}================================================${NC}"

if az ad sp show --id "$POWER_PLATFORM_API_ID" &> /dev/null; then
    echo -e "${GREEN}✓${NC} Power Platform service principal exists in tenant"
    SP_NAME=$(az ad sp show --id "$POWER_PLATFORM_API_ID" --query appDisplayName -o tsv)
    echo -e "  Name: ${GREEN}${SP_NAME}${NC}"
else
    echo -e "${YELLOW}Power Platform service principal not found. Creating it...${NC}"
    if az ad sp create --id "$POWER_PLATFORM_API_ID" &> /dev/null; then
        echo -e "${GREEN}✓${NC} Service principal created successfully"
        SP_NAME=$(az ad sp show --id "$POWER_PLATFORM_API_ID" --query appDisplayName -o tsv)
        echo -e "  Name: ${GREEN}${SP_NAME}${NC}"
    else
        echo -e "${RED}✗${NC} Failed to create service principal"
        echo -e "${YELLOW}You may need admin rights. Try running:${NC}"
        echo -e "  az ad sp create --id $POWER_PLATFORM_API_ID"
        exit 1
    fi
fi

echo ""
echo -e "${BLUE}Step 2: Getting permission ID${NC}"
echo -e "${BLUE}================================================${NC}"

# Get all available permissions
echo -e "${YELLOW}Available permissions from Power Platform API:${NC}"
az ad sp show --id "$POWER_PLATFORM_API_ID" --query "oauth2PermissionScopes[].{Value:value, ID:id, Name:adminConsentDisplayName}" -o table

# Try to get user_impersonation permission ID
PERMISSION_ID=$(az ad sp show --id "$POWER_PLATFORM_API_ID" --query "oauth2PermissionScopes[?value=='user_impersonation'].id" -o tsv)

if [ -z "$PERMISSION_ID" ]; then
    echo -e "${YELLOW}Warning: 'user_impersonation' permission not found${NC}"
    echo -e "${YELLOW}Trying to get first available delegated permission...${NC}"
    PERMISSION_ID=$(az ad sp show --id "$POWER_PLATFORM_API_ID" --query "oauth2PermissionScopes[0].id" -o tsv)
    PERMISSION_NAME=$(az ad sp show --id "$POWER_PLATFORM_API_ID" --query "oauth2PermissionScopes[0].value" -o tsv)
    echo -e "${YELLOW}Using permission: ${PERMISSION_NAME}${NC}"
fi

if [ -z "$PERMISSION_ID" ]; then
    echo -e "${RED}✗${NC} Could not find any suitable permissions"
    exit 1
fi

echo -e "${GREEN}✓${NC} Permission ID: ${GREEN}${PERMISSION_ID}${NC}"

echo ""
echo -e "${BLUE}Step 3: Adding API permission to app${NC}"
echo -e "${BLUE}================================================${NC}"

# Check if permission already exists
EXISTING_PERMS=$(az ad app permission list --id "$APP_ID" --query "[?resourceAppId=='$POWER_PLATFORM_API_ID'].resourceAccess[].id" -o tsv)

if echo "$EXISTING_PERMS" | grep -q "$PERMISSION_ID"; then
    echo -e "${GREEN}✓${NC} Permission already exists in app registration"
else
    echo -e "${YELLOW}Adding permission to app...${NC}"
    if az ad app permission add \
        --id "$APP_ID" \
        --api "$POWER_PLATFORM_API_ID" \
        --api-permissions "${PERMISSION_ID}=Scope" &> /dev/null; then
        echo -e "${GREEN}✓${NC} Permission added successfully"
    else
        echo -e "${RED}✗${NC} Failed to add permission"
        echo -e "${YELLOW}You may need Application.ReadWrite.All permission${NC}"
        exit 1
    fi
fi

echo ""
echo -e "${BLUE}Step 4: Granting admin consent${NC}"
echo -e "${BLUE}================================================${NC}"

echo -e "${YELLOW}Attempting to grant admin consent...${NC}"
echo -e "${YELLOW}(This requires admin rights)${NC}"
echo ""

if az ad app permission admin-consent --id "$APP_ID" &> /dev/null; then
    echo -e "${GREEN}✓${NC} Admin consent granted successfully!"
else
    echo -e "${RED}✗${NC} Failed to grant admin consent automatically"
    echo ""
    echo -e "${YELLOW}This could mean:${NC}"
    echo -e "  1. You don't have admin rights (need Application Administrator or Global Administrator role)"
    echo -e "  2. Additional security policies are in place"
    echo ""
    echo -e "${YELLOW}Manual steps:${NC}"
    echo -e "  1. Go to: ${BLUE}https://portal.azure.com${NC}"
    echo -e "  2. Navigate to: Azure AD > App registrations > A2A ice cream agent"
    echo -e "  3. Click: API permissions"
    echo -e "  4. Click: 'Grant admin consent for [Your Organization]'"
    echo ""
    echo -e "${YELLOW}OR ask your Azure AD administrator to run:${NC}"
    echo -e "  ${GREEN}az ad app permission admin-consent --id $APP_ID${NC}"
    echo ""

    # Generate consent URL as alternative
    echo -e "${YELLOW}Alternative: User-level consent URL${NC}"
    echo -e "  Open this URL to consent for your user only:"
    echo -e "  ${BLUE}https://login.microsoftonline.com/${TENANT_ID}/oauth2/v2.0/authorize?client_id=${APP_ID}&response_type=code&redirect_uri=https://testing.roelschenk.com&response_mode=query&scope=https://api.powerplatform.com/.default&prompt=consent${NC}"
    echo ""
fi

echo ""
echo -e "${BLUE}Step 5: Verification${NC}"
echo -e "${BLUE}================================================${NC}"

# List current permissions
echo -e "${YELLOW}Current API permissions:${NC}"
az ad app permission list --id "$APP_ID" --query "[].{API:resourceAppId, Permissions:resourceAccess[].id}" -o table

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}Setup Complete!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo -e "${YELLOW}Next steps:${NC}"
echo -e "  1. Verify consent status in Azure Portal (look for green checkmarks)"
echo -e "  2. Get a fresh token: ${GREEN}az account get-access-token --resource api://$APP_ID${NC}"
echo -e "  3. Test the proxy server (see CONSENT_SETUP_GUIDE.md for test commands)"
echo ""
echo -e "${YELLOW}If you see 'invalid_grant' errors:${NC}"
echo -e "  - Wait 5-10 minutes for consent to propagate"
echo -e "  - Clear token cache: ${GREEN}az account clear && az login${NC}"
echo -e "  - Check Azure Portal for consent status"
echo ""
echo -e "${BLUE}For detailed troubleshooting, see: CONSENT_SETUP_GUIDE.md${NC}"
echo ""
