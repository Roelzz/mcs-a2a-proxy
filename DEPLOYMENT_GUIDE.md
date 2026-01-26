# MCS Proxy A2A Server - Deployment Guide

## Overview

This guide covers deployment options for the MCS Proxy A2A Server, from local testing to cloud production environments.

**Current Status:** Server is working and tested on localhost
**Target Audience:** Developers learning A2A/OBO patterns and those deploying for production

---

## Table of Contents

1. [Azure AD Permission Setup](#azure-ad-permission-setup)
2. [Local Deployment (Current)](#local-deployment-current)
3. [Production Considerations](#production-considerations)
4. [Cloud Deployment Options](#cloud-deployment-options)
5. [Docker Deployment](#docker-deployment)
6. [Security Checklist](#security-checklist)
7. [Monitoring & Logging](#monitoring--logging)

---

## Azure AD Permission Setup

Before deploying, you must configure Azure AD API permissions for OBO token exchange.

**Error This Fixes:**
```
AADSTS65001: The user or administrator has not consented to use the application
```

### Quick Setup (Automated)

```bash
# Run the automated setup script
./setup_consent.sh
```

This script will:
- Check if Power Platform API exists in your tenant
- Add the API permission to your app
- Attempt to grant admin consent
- Show alternative options if admin consent fails

### Manual Setup Methods

#### Method 1: Azure Portal (Visual)

1. **Navigate to App Registration:**
   - Go to: https://portal.azure.com
   - Search for "App registrations"
   - Find and click your app
   - Click "API permissions" in left sidebar

2. **Add Power Platform API Permission:**
   - Click "+ Add a permission"
   - Look for "APIs my organization uses"
   - Search for "PowerApps-Advisor", "Power Platform", or "Dynamics CRM"
   - Select "Delegated permissions"
   - Check `user_impersonation` permission
   - Click "Add permissions"

3. **Grant Admin Consent:**
   - Click "Grant admin consent for [Your Organization]"
   - Click "Yes" to confirm
   - Wait for green checkmarks to appear

**Direct link to your app:**
```
https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationMenuBlade/~/CallAnAPI/appId/YOUR_CLIENT_ID
```

#### Method 2: Azure CLI (Recommended)

```bash
# 1. Ensure Power Platform service principal exists
az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43

# If not found, create it:
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43

# 2. Get the permission scope ID
PERMISSION_ID=$(az ad sp show --id 8578e004-a5c6-46e7-913e-12f58912df43 \
  --query "oauth2PermissionScopes[?value=='user_impersonation'].id" -o tsv)

# 3. Add API permission to your app
az ad app permission add \
  --id YOUR_CLIENT_ID \
  --api 8578e004-a5c6-46e7-913e-12f58912df43 \
  --api-permissions $PERMISSION_ID=Scope

# 4. Grant admin consent
az ad app permission admin-consent --id YOUR_CLIENT_ID
```

#### Method 3: PowerShell

```powershell
# Install and connect
Install-Module Microsoft.Graph -Scope CurrentUser
Connect-MgGraph -Scopes "Application.ReadWrite.All", "AppRoleAssignment.ReadWrite.All"

# Variables
$appId = "YOUR_CLIENT_ID"
$resourceAppId = "8578e004-a5c6-46e7-913e-12f58912df43"

# Get your app and Power Platform SP
$app = Get-MgApplication -Filter "appId eq '$appId'"
$resourceSp = Get-MgServicePrincipal -Filter "appId eq '$resourceAppId'"

# Get permission
$permission = $resourceSp.Oauth2PermissionScopes | Where-Object { $_.Value -eq "user_impersonation" }

# Add permission
$requiredResourceAccess = @{
    ResourceAppId = $resourceAppId
    ResourceAccess = @(@{
        Id = $permission.Id
        Type = "Scope"
    })
}
Update-MgApplication -ApplicationId $app.Id -RequiredResourceAccess @($requiredResourceAccess)

# Grant consent
$appSp = Get-MgServicePrincipal -Filter "appId eq '$appId'"
New-MgOauth2PermissionGrant -ClientId $appSp.Id -ConsentType "AllPrincipals" `
  -ResourceId $resourceSp.Id -Scope "user_impersonation"
```

### Verification

**1. Check Azure Portal:**
- Go to API permissions
- Look for "PowerApps-Advisor" or "Dynamics CRM"
- Status should show "Granted for [Your Org]" with green checkmark

**2. Test the server:**
```bash
# Get fresh token
TOKEN=$(az account get-access-token --resource api://YOUR_CLIENT_ID | jq -r .accessToken)

# Test message send
curl -X POST http://localhost:2009/ \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "jsonrpc":"2.0",
    "id":"test-1",
    "method":"message/send",
    "params":{
      "contextId":"test",
      "message":{"messageId":"1","role":"user","parts":[{"type":"text","text":"Hello"}]}
    }
  }'

# Should return task with status, not invalid_grant error
```

### Troubleshooting

**"Access denied" when granting consent:**
- You don't have admin rights
- Ask your Azure AD admin to run: `az ad app permission admin-consent --id YOUR_CLIENT_ID`
- Or use user-level consent (see setup script output)

**"Power Platform service principal not found":**
```bash
az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43
```

**Still getting "invalid_grant" after consent:**
```bash
# Clear token cache
az account clear
az login

# Wait 5-10 minutes for consent to propagate
# Get fresh token and test again
```

---

## Local Deployment (Current)

### Current Setup ✅

You're already running this successfully!

```bash
# Start server
cd /Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server
uv run python3 proxy.py

# Or run in background with logs
uv run python3 proxy.py > /tmp/proxy.log 2>&1 &
```

**Configuration:**
- Port: 2009
- Base URL: https://testing.roelschenk.com (configured, but running on localhost)
- Auth Mode: microsoft
- Logs: /tmp/proxy.log

### Making it Accessible on Your Network

If you want others on your local network to access it:

1. **Find your local IP:**
   ```bash
   ifconfig | grep "inet " | grep -v 127.0.0.1
   ```

2. **Update .env:**
   ```bash
   BASE_URL=http://YOUR_LOCAL_IP:2009
   ```

3. **Allow firewall access:**
   ```bash
   # macOS
   sudo /usr/libexec/ApplicationFirewall/socketfilterfw --add /path/to/python
   sudo /usr/libexec/ApplicationFirewall/socketfilterfw --unblock /path/to/python
   ```

4. **Clients can now connect:**
   ```bash
   curl http://YOUR_LOCAL_IP:2009/health
   ```

### Auto-start on Login (macOS)

Create a LaunchAgent to start automatically:

```bash
# Create plist file
cat > ~/Library/LaunchAgents/com.user.mcs-proxy.plist << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.mcs-proxy</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server/.venv/bin/python3</string>
        <string>/Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server/proxy.py</string>
    </array>
    <key>WorkingDirectory</key>
    <string>/Users/roelschenk/Downloads/ClaudeProjects/mcs_proxy_a2a_server</string>
    <key>StandardOutPath</key>
    <string>/tmp/mcs-proxy-stdout.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/mcs-proxy-stderr.log</string>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
EOF

# Load the agent
launchctl load ~/Library/LaunchAgents/com.user.mcs-proxy.plist

# Start now
launchctl start com.user.mcs-proxy

# Check status
launchctl list | grep mcs-proxy
```

---

## Production Considerations

### Before Deploying to Production

**1. Environment Variables**
- ✅ Review all .env values
- ✅ Ensure client secret is secure and not exposed
- ⚠️ Never commit .env to version control
- ✅ Use environment-specific .env files

**2. Logging**
```bash
# Change in .env
LOG_LEVEL=INFO  # From DEBUG

# Or use structured logging
LOG_LEVEL=WARNING  # For production
```

**3. HTTPS/TLS**
- ⚠️ Current: HTTP only (localhost is fine)
- ✅ Production: MUST use HTTPS
- Options: Reverse proxy (nginx), Load balancer, Cloud provider TLS

**4. Secret Management**
- Current: .env file
- Production options:
  - Azure Key Vault
  - AWS Secrets Manager
  - HashiCorp Vault
  - Kubernetes Secrets

**5. Process Management**
- Current: Manual start/stop
- Production: systemd, supervisord, or container orchestration

---

## Cloud Deployment Options

### Option 1: Azure App Service (Recommended for Azure ecosystem)

**Pros:** Native Azure integration, easy scaling, managed TLS
**Cons:** Azure-specific, cost

**Steps:**

1. **Prepare for deployment:**
   ```bash
   # Create requirements.txt from pyproject.toml
   pip freeze > requirements.txt

   # Create startup script
   cat > startup.sh << 'EOF'
   #!/bin/bash
   python3 proxy.py
   EOF
   chmod +x startup.sh
   ```

2. **Create App Service:**
   ```bash
   # Install Azure CLI
   brew install azure-cli

   # Login
   az login

   # Create resource group
   az group create --name mcs-proxy-rg --location eastus

   # Create App Service plan
   az appservice plan create \
     --name mcs-proxy-plan \
     --resource-group mcs-proxy-rg \
     --sku B1 \
     --is-linux

   # Create web app
   az webapp create \
     --resource-group mcs-proxy-rg \
     --plan mcs-proxy-plan \
     --name mcs-proxy-app \
     --runtime "PYTHON:3.11"
   ```

3. **Configure environment variables:**
   ```bash
   az webapp config appsettings set \
     --resource-group mcs-proxy-rg \
     --name mcs-proxy-app \
     --settings \
       AZURE_AD_TENANT_ID="your-tenant-id" \
       AZURE_AD_CLIENT_ID="your-client-id" \
       AZURE_AD_CLIENT_SECRET="@Microsoft.KeyVault(...)" \
       COPILOT_ENVIRONMENT_ID="your-env-id" \
       COPILOT_AGENT_IDENTIFIER="your-agent-id" \
       PORT="8000" \
       AUTH_MODE="microsoft" \
       LOG_LEVEL="INFO" \
       BASE_URL="https://mcs-proxy-app.azurewebsites.net"
   ```

4. **Deploy:**
   ```bash
   # Deploy from local Git
   az webapp deployment source config-local-git \
     --name mcs-proxy-app \
     --resource-group mcs-proxy-rg

   # Or deploy via GitHub Actions (recommended)
   # See: https://learn.microsoft.com/azure/app-service/deploy-github-actions
   ```

5. **Configure custom domain & TLS:**
   ```bash
   az webapp config hostname add \
     --webapp-name mcs-proxy-app \
     --resource-group mcs-proxy-rg \
     --hostname testing.roelschenk.com

   # TLS is automatic with App Service Managed Certificate
   ```

### Option 2: AWS Elastic Beanstalk

**Pros:** Easy deployment, auto-scaling, good AWS integration
**Cons:** AWS-specific, learning curve

**Steps:**

1. **Install EB CLI:**
   ```bash
   pip install awsebcli
   ```

2. **Initialize:**
   ```bash
   eb init -p python-3.11 mcs-proxy-app --region us-east-1
   ```

3. **Create environment:**
   ```bash
   eb create mcs-proxy-env \
     --envvars \
       AZURE_AD_TENANT_ID=your-tenant-id,\
       AZURE_AD_CLIENT_ID=your-client-id,\
       PORT=8000,\
       AUTH_MODE=microsoft
   ```

4. **Deploy:**
   ```bash
   eb deploy
   ```

### Option 3: Google Cloud Run

**Pros:** Serverless, auto-scaling, pay-per-use
**Cons:** Cold starts, GCP-specific

**Steps:**

1. **Create Dockerfile** (see Docker section below)

2. **Deploy:**
   ```bash
   gcloud run deploy mcs-proxy \
     --source . \
     --platform managed \
     --region us-central1 \
     --allow-unauthenticated \
     --set-env-vars="AZURE_AD_TENANT_ID=...,AZURE_AD_CLIENT_ID=..."
   ```

### Option 4: DigitalOcean App Platform

**Pros:** Simple, good pricing, easy to use
**Cons:** Less features than major clouds

**Steps:**
1. Push code to GitHub
2. Connect GitHub repo in DigitalOcean App Platform
3. Configure environment variables in UI
4. Deploy automatically

### Option 5: Heroku

**Pros:** Easiest deployment, good for learning
**Cons:** More expensive for production

**Steps:**
```bash
# Install Heroku CLI
brew install heroku

# Login
heroku login

# Create app
heroku create mcs-proxy-app

# Set config
heroku config:set AZURE_AD_TENANT_ID=your-tenant-id
heroku config:set AZURE_AD_CLIENT_ID=your-client-id
# ... set other vars

# Create Procfile
echo "web: python3 proxy.py" > Procfile

# Deploy
git push heroku main
```

---

## Docker Deployment

### Dockerfile

Create `Dockerfile`:

```dockerfile
FROM python:3.11-slim

WORKDIR /app

# Install uv (if you want to keep using it)
RUN pip install uv

# Copy project files
COPY pyproject.toml uv.lock ./
COPY proxy.py ./

# Install dependencies
RUN uv sync --frozen

# Expose port
EXPOSE 2009

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD python3 -c "import urllib.request; urllib.request.urlopen('http://localhost:2009/health')" || exit 1

# Run the application
CMD ["uv", "run", "python3", "proxy.py"]
```

### Build and Run

```bash
# Build image
docker build -t mcs-proxy:latest .

# Run locally
docker run -d \
  --name mcs-proxy \
  -p 2009:2009 \
  --env-file .env \
  mcs-proxy:latest

# View logs
docker logs -f mcs-proxy

# Stop
docker stop mcs-proxy
```

### Docker Compose

Create `docker-compose.yml`:

```yaml
version: '3.8'

services:
  mcs-proxy:
    build: .
    container_name: mcs-proxy
    ports:
      - "2009:2009"
    environment:
      - AZURE_AD_TENANT_ID=${AZURE_AD_TENANT_ID}
      - AZURE_AD_CLIENT_ID=${AZURE_AD_CLIENT_ID}
      - AZURE_AD_CLIENT_SECRET=${AZURE_AD_CLIENT_SECRET}
      - COPILOT_ENVIRONMENT_ID=${COPILOT_ENVIRONMENT_ID}
      - COPILOT_AGENT_IDENTIFIER=${COPILOT_AGENT_IDENTIFIER}
      - PORT=2009
      - AUTH_MODE=microsoft
      - LOG_LEVEL=INFO
      - BASE_URL=https://testing.roelschenk.com
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:2009/health"]
      interval: 30s
      timeout: 3s
      retries: 3
      start_period: 5s
```

**Usage:**
```bash
# Start
docker-compose up -d

# View logs
docker-compose logs -f

# Stop
docker-compose down
```

### Push to Docker Hub (Optional)

```bash
# Login
docker login

# Tag
docker tag mcs-proxy:latest yourusername/mcs-proxy:latest

# Push
docker push yourusername/mcs-proxy:latest
```

---

## Security Checklist

### ✅ Authentication & Authorization
- [x] Azure AD authentication enabled
- [x] JWT token validation
- [x] OBO token exchange
- [ ] Rate limiting (consider adding)
- [ ] IP whitelisting (if needed)

### ✅ Secrets Management
- [x] Client secret in .env (local)
- [ ] Move to Key Vault/Secrets Manager for production
- [x] .env in .gitignore
- [ ] Rotate secrets regularly

### ✅ Network Security
- [ ] HTTPS/TLS required in production
- [ ] Firewall rules configured
- [ ] CORS configured if needed
- [ ] DDoS protection (via cloud provider)

### ✅ Application Security
- [x] Input validation (A2A SDK handles this)
- [ ] Request size limits
- [ ] Timeout configurations
- [ ] Error message sanitization

### ✅ Monitoring
- [ ] Logging configured
- [ ] Alerting set up
- [ ] Metrics collection
- [ ] Health check monitoring

---

## Monitoring & Logging

### Application Insights (Azure)

```python
# Add to proxy.py
from applicationinsights import TelemetryClient

tc = TelemetryClient(os.getenv('APPINSIGHTS_KEY'))

# In your code
tc.track_event('message_sent', {'user': user.email})
tc.track_metric('response_time', duration)
tc.flush()
```

### CloudWatch (AWS)

```python
import boto3

cloudwatch = boto3.client('cloudwatch')
cloudwatch.put_metric_data(
    Namespace='MCSProxy',
    MetricData=[
        {
            'MetricName': 'RequestCount',
            'Value': 1,
            'Unit': 'Count'
        }
    ]
)
```

### Structured Logging

```python
import logging
import json

class JSONFormatter(logging.Formatter):
    def format(self, record):
        return json.dumps({
            'timestamp': self.formatTime(record),
            'level': record.levelname,
            'message': record.getMessage(),
            'logger': record.name
        })

handler = logging.StreamHandler()
handler.setFormatter(JSONFormatter())
logger.addHandler(handler)
```

---

## Cost Estimates (Monthly)

### Local Deployment
- **Cost:** $0 (electricity only)
- **Good for:** Personal testing, learning

### Cloud Options (Estimated)
- **Azure App Service (B1):** ~$13/month
- **AWS Elastic Beanstalk (t3.micro):** ~$10/month
- **Google Cloud Run:** ~$5-20/month (pay-per-use)
- **DigitalOcean App:** ~$5-12/month
- **Heroku (Basic):** ~$7/month

*Prices approximate, check current pricing*

---

## Scaling Considerations

### Current Architecture
- Single process
- In-memory state (conversation mapping)
- Good for: 10-100 concurrent users

### For Higher Scale

**1. Add Redis for State:**
```python
# Replace in-memory dict with Redis
import redis

redis_client = redis.Redis(host='localhost', port=6379)
# Store: redis_client.set(f"conv:{context_id}", conversation_id)
# Retrieve: redis_client.get(f"conv:{context_id}")
```

**2. Load Balancing:**
- Use multiple instances behind load balancer
- Session affinity not required (stateless with Redis)

**3. Horizontal Scaling:**
- Deploy multiple containers/instances
- Use managed Kubernetes (AKS, EKS, GKE)

---

## Maintenance & Updates

### Regular Tasks
- Monitor logs for errors
- Review performance metrics
- Update dependencies monthly
- Rotate secrets quarterly
- Test disaster recovery

### Updating the Application

```bash
# Pull latest changes
git pull

# Update dependencies
uv sync

# Restart service
systemctl restart mcs-proxy  # Linux
# or
launchctl restart com.user.mcs-proxy  # macOS
```

---

## Troubleshooting Deployment Issues

### Issue: Port already in use
```bash
# Find process
lsof -ti:2009

# Kill it
kill -9 $(lsof -ti:2009)
```

### Issue: Permission denied
```bash
# Use higher port (> 1024) or run with sudo
# Better: use port 8000 or 8080
```

### Issue: Can't connect from external
```bash
# Check if listening on all interfaces
netstat -an | grep 2009

# Should show 0.0.0.0:2009, not 127.0.0.1:2009
# Fix: Ensure server binds to 0.0.0.0 (already configured)
```

---

## Recommended Deployment for Learning

**For your use case (personal testing, documentation for others):**

### Current Setup (Keep it!)
✅ **Local deployment on localhost:2009**
- Easy to test
- No cloud costs
- Full control
- Perfect for learning

### Add These Improvements:
1. **Docker image** - Makes it reproducible for others
2. **Auto-start on login** - Convenience
3. **Better logging** - Learning tool

### When to Move to Cloud:
- Need external access
- Want to share with team
- Production application
- Learning cloud deployment patterns

---

## Next Steps

Based on your use case (personal testing + documentation):

1. ✅ **Keep current localhost setup** - It's perfect
2. ✅ **Document what you learned** - You're doing this
3. ⚙️ **Optional: Create Docker image** - Helps others reproduce
4. ⚙️ **Optional: Add systemd/launchd service** - Auto-start convenience

**You're already in the ideal setup for learning and sharing knowledge!** 🎉
