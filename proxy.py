#!/usr/bin/env python3
"""
A2A Proxy to Microsoft Copilot Studio

This proxy server implements the A2A protocol and forwards requests to
Microsoft Copilot Studio agents using the Direct-to-Engine API.
"""

import logging
import os
import json
import time
import uuid
import base64
from typing import Optional, Dict

from dotenv import load_dotenv
from msal import ConfidentialClientApplication

from a2a.server.agent_execution import AgentExecutor, RequestContext
from a2a.server.apps import A2AStarletteApplication
from a2a.server.events import EventQueue
from a2a.server.request_handlers import DefaultRequestHandler
from a2a.server.tasks import InMemoryTaskStore
from a2a.types import AgentCapabilities, AgentCard, AgentSkill, Task, TaskState, TaskStatus
from a2a.utils import new_agent_text_message

from starlette.responses import JSONResponse
from starlette.routing import Route
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request
from starlette.authentication import AuthenticationBackend, AuthCredentials, SimpleUser
from starlette.middleware.authentication import AuthenticationMiddleware

import jwt
from jwt import PyJWKClient

from microsoft_agents.activity import ActivityTypes
from microsoft_agents.copilotstudio.client import ConnectionSettings, CopilotClient
from microsoft_agents.copilotstudio.client.power_platform_cloud import PowerPlatformCloud
from microsoft_agents.copilotstudio.client.agent_type import AgentType

# Load environment variables
load_dotenv()

# Configure logging
logging.basicConfig(
    level=os.getenv("LOG_LEVEL", "INFO"),
    format="%(asctime)s - %(name)s - %(levelname)s - %(message)s"
)
logger = logging.getLogger(__name__)

# Configuration
PORT = int(os.getenv("PORT", "2009"))
BASE_URL = os.getenv("BASE_URL", f"http://localhost:{PORT}")


# ============================================================================
# MIDDLEWARE: Request Logging
# ============================================================================

class RequestLoggingMiddleware(BaseHTTPMiddleware):
    """Middleware to log all incoming requests and responses for debugging"""

    async def dispatch(self, request: Request, call_next):
        # Log request details
        logger.info("=" * 80)
        logger.info(f"INCOMING REQUEST:")
        logger.info(f"  Method: {request.method}")
        logger.info(f"  URL: {request.url}")
        logger.info(f"  Path: {request.url.path}")
        logger.info(f"  Query: {request.url.query}")
        logger.info(f"  Client: {request.client.host}:{request.client.port}" if request.client else "  Client: Unknown")

        # Log headers
        logger.info(f"  Headers:")
        for header, value in request.headers.items():
            # Redact sensitive headers
            if header.lower() in ['authorization', 'cookie']:
                logger.info(f"    {header}: [REDACTED]")
            else:
                logger.info(f"    {header}: {value}")

        # Log body for POST requests
        if request.method == "POST":
            try:
                body = await request.body()
                if body:
                    try:
                        body_json = json.loads(body.decode('utf-8'))
                        logger.info(f"  Body (JSON):")
                        logger.info(f"    {json.dumps(body_json, indent=2)}")
                    except:
                        logger.info(f"  Body (raw): {body.decode('utf-8')[:500]}")

                    # Rebuild request with body for next middleware
                    async def receive():
                        return {"type": "http.request", "body": body}
                    request._receive = receive
            except Exception as e:
                logger.error(f"  Error reading body: {e}")

        # Process request
        response = await call_next(request)

        # Log response details
        logger.info(f"OUTGOING RESPONSE:")
        logger.info(f"  Status: {response.status_code}")
        logger.info(f"  Headers:")
        for header, value in response.headers.items():
            logger.info(f"    {header}: {value}")

        # Log response body
        try:
            response_body = b""
            async for chunk in response.body_iterator:
                response_body += chunk

            if response_body:
                try:
                    response_json = json.loads(response_body.decode('utf-8'))
                    logger.info(f"  Body (JSON):")
                    logger.info(f"    {json.dumps(response_json, indent=2)}")
                except:
                    logger.info(f"  Body (raw): {response_body.decode('utf-8')[:500]}")

            # Rebuild response with body
            from starlette.responses import Response
            response = Response(
                content=response_body,
                status_code=response.status_code,
                headers=dict(response.headers),
                media_type=response.media_type
            )
        except Exception as e:
            logger.error(f"  Error reading response body: {e}")

        logger.info("=" * 80)

        return response


# ============================================================================
# AUTH: Azure AD Authentication
# ============================================================================

class AzureADUser(SimpleUser):
    """Authenticated user from Azure AD JWT token"""

    def __init__(self, name: str, email: str, oid: str, claims: dict, token: str = None):
        super().__init__(name)
        self.email = email
        self.oid = oid  # Object ID (unique user identifier)
        self.claims = claims  # Full JWT claims
        self.token = token  # Raw JWT token (for OBO exchange)

    @property
    def display_name(self) -> str:
        """Get user's display name from claims"""
        return (
            self.claims.get("name") or
            self.claims.get("preferred_username") or
            self.claims.get("email") or
            self.username
        )


class ServiceAccountUser(SimpleUser):
    """Authenticated service account from client credentials"""

    def __init__(self, client_id: str, tenant_id: str, name: str):
        super().__init__(client_id)
        self.client_id = client_id
        self.tenant_id = tenant_id
        self.name = name
        self.is_service_account = True

    @property
    def display_name(self) -> str:
        """Get service account display name"""
        return self.name


class AzureADAuthBackend(AuthenticationBackend):
    """Azure AD JWT token validation backend"""

    def __init__(self):
        self.tenant_id = os.getenv("AZURE_AD_TENANT_ID")
        self.client_id = os.getenv("AZURE_AD_CLIENT_ID")

        # Support multiple audiences (comma-separated)
        audience_str = os.getenv("AZURE_AD_AUDIENCE", self.client_id)
        if "," in audience_str:
            self.audience = [aud.strip() for aud in audience_str.split(",")]
        else:
            self.audience = audience_str

        # Support multiple issuers (comma-separated) for v1.0 and v2.0 tokens
        issuer_str = os.getenv(
            "AZURE_AD_ISSUER",
            f"https://login.microsoftonline.com/{self.tenant_id}/v2.0"
        )
        if "," in issuer_str:
            self.issuer = [iss.strip() for iss in issuer_str.split(",")]
        else:
            self.issuer = issuer_str

        # Validate configuration
        if not self.tenant_id or not self.client_id:
            raise ValueError(
                "AZURE_AD_TENANT_ID and AZURE_AD_CLIENT_ID required when AUTH_MODE=microsoft"
            )

        # JWKS URL for Azure AD public keys
        self.jwks_url = f"https://login.microsoftonline.com/{self.tenant_id}/discovery/v2.0/keys"
        self.jwks_client = PyJWKClient(self.jwks_url)

        logger.info(f"Azure AD Auth configured:")
        logger.info(f"  Tenant ID: {self.tenant_id}")
        logger.info(f"  Client ID: {self.client_id}")
        logger.info(f"  Audience: {self.audience}")
        logger.info(f"  Issuer: {self.issuer}")
        logger.info(f"  JWKS URL: {self.jwks_url}")

    async def authenticate(self, request):
        """Authenticate request using Azure AD JWT token or MCS headers"""

        # Skip authentication for health check endpoint
        if request.url.path == "/health":
            return None

        # Method 1: Try OAuth Authorization header (standard approach)
        auth_header = request.headers.get("Authorization")
        if auth_header:
            # Extract Bearer token
            parts = auth_header.split()
            if len(parts) == 2 and parts[0].lower() == "bearer":
                return await self._authenticate_jwt(parts[1])
            else:
                logger.warning(f"Invalid Authorization header format: {auth_header[:50]}")

        # Method 2: Try Microsoft Copilot Studio headers (MCS through API Management)
        mcs_principal_id = request.headers.get("x-ms-client-principal-id")
        mcs_tenant_id = request.headers.get("x-ms-client-tenant-id")

        if mcs_principal_id and mcs_tenant_id:
            # Verify tenant matches
            if mcs_tenant_id == self.tenant_id:
                return await self._authenticate_mcs_headers(request, mcs_principal_id, mcs_tenant_id)
            else:
                logger.warning(f"MCS tenant mismatch. Expected: {self.tenant_id}, Got: {mcs_tenant_id}")

        # No valid authentication found
        logger.warning("No valid authentication found (no OAuth token or MCS headers)")
        return None

    async def _authenticate_mcs_headers(self, request, principal_id, tenant_id):
        """Authenticate using Microsoft Copilot Studio headers"""
        try:
            # Extract user information from MCS headers
            object_id = request.headers.get("x-ms-client-object-id", principal_id)
            agent_name = request.headers.get("x-ms-entra-agent-name", "Unknown Agent")

            # Create user from MCS headers (no email available in headers)
            user = AzureADUser(
                name=agent_name,
                email=f"{principal_id}@mcs",  # Placeholder email
                oid=object_id,
                claims={
                    "oid": object_id,
                    "tid": tenant_id,
                    "source": "mcs-headers",
                    "x-ms-client-principal-id": principal_id,
                    "x-ms-entra-agent-name": agent_name
                }
            )

            logger.info(f"Authenticated via MCS headers: {agent_name} (principal: {principal_id})")
            logger.debug(f"MCS authentication - Tenant: {tenant_id}, Object ID: {object_id}")

            return AuthCredentials(["authenticated", "mcs"]), user

        except Exception as e:
            logger.error(f"Error authenticating MCS headers: {e}", exc_info=True)
            return None

    async def _authenticate_jwt(self, token):
        """Authenticate using JWT token"""
        try:
            # Get signing key from JWKS
            signing_key = self.jwks_client.get_signing_key_from_jwt(token)

            # Decode and validate JWT
            claims = jwt.decode(
                token,
                signing_key.key,
                algorithms=["RS256"],
                audience=self.audience,
                issuer=self.issuer,
                options={
                    "verify_signature": True,
                    "verify_exp": True,
                    "verify_aud": True,
                    "verify_iss": True,
                }
            )

            # Extract user information
            name = claims.get("name", claims.get("preferred_username", "Unknown"))
            email = claims.get("email", claims.get("preferred_username", ""))
            oid = claims.get("oid", claims.get("sub", ""))

            user = AzureADUser(
                name=name,
                email=email,
                oid=oid,
                claims=claims,
                token=token  # Store raw token for OBO exchange
            )

            logger.info(f"Successfully authenticated via JWT: {user.display_name} ({user.email})")
            logger.debug(f"JWT claims: {claims}")

            return AuthCredentials(["authenticated"]), user

        except jwt.ExpiredSignatureError:
            logger.warning("JWT token expired")
            return None
        except jwt.InvalidAudienceError:
            logger.warning(f"Invalid audience. Expected: {self.audience}")
            return None
        except jwt.InvalidIssuerError:
            logger.warning(f"Invalid issuer. Expected: {self.issuer}")
            return None
        except jwt.InvalidTokenError as e:
            logger.warning(f"Invalid JWT token: {e}")
            return None
        except Exception as e:
            logger.error(f"Error validating JWT: {e}", exc_info=True)
            return None


class MultiTenantAuthBackend(AuthenticationBackend):
    """Multi-tenant authentication backend supporting both JWT and client credentials"""

    def __init__(self):
        self.proxy_tenant_id = os.getenv("AZURE_AD_TENANT_ID")
        self.client_id = os.getenv("AZURE_AD_CLIENT_ID")

        # Support multiple audiences (comma-separated)
        audience_str = os.getenv("AZURE_AD_AUDIENCE", self.client_id)
        if "," in audience_str:
            self.audience = [aud.strip() for aud in audience_str.split(",")]
        else:
            self.audience = audience_str

        # Load allowed customer tenant IDs
        allowed_tenants_str = os.getenv("ALLOWED_TENANTS", "")
        self.allowed_tenants = set([t.strip() for t in allowed_tenants_str.split(",") if t.strip()])

        # Load customer credentials for service account auth
        customer_creds_str = os.getenv("CUSTOMER_CREDENTIALS", "{}")
        try:
            self.customer_credentials = json.loads(customer_creds_str)
        except json.JSONDecodeError as e:
            logger.error(f"Failed to parse CUSTOMER_CREDENTIALS: {e}")
            self.customer_credentials = {}

        # JWKS client cache per tenant
        self.jwks_clients: Dict[str, PyJWKClient] = {}

        # Validate configuration
        if not self.proxy_tenant_id or not self.client_id:
            raise ValueError(
                "AZURE_AD_TENANT_ID and AZURE_AD_CLIENT_ID required when AUTH_MODE=hybrid"
            )

        if not self.allowed_tenants:
            logger.warning("No ALLOWED_TENANTS configured - only service account auth will work")

        logger.info(f"Multi-tenant hybrid auth configured:")
        logger.info(f"  Proxy Tenant ID: {self.proxy_tenant_id}")
        logger.info(f"  Client ID: {self.client_id}")
        logger.info(f"  Audience: {self.audience}")
        logger.info(f"  Allowed tenants: {len(self.allowed_tenants)} tenants")
        logger.info(f"  Service accounts: {len(self.customer_credentials)} accounts")

    async def authenticate(self, request):
        """Authenticate request using JWT or client credentials"""

        # Skip authentication for health check endpoint
        if request.url.path == "/health":
            return None

        # Method 1: Try OAuth Authorization header
        auth_header = request.headers.get("Authorization")
        if auth_header:
            parts = auth_header.split()

            # Try Bearer token (JWT)
            if len(parts) == 2 and parts[0].lower() == "bearer":
                return await self._authenticate_jwt(parts[1])

            # Try Basic auth (client credentials)
            if len(parts) == 2 and parts[0].lower() == "basic":
                return await self._authenticate_client_credentials(parts[1])

            logger.warning(f"Invalid Authorization header format: {auth_header[:50]}")

        # No valid authentication found
        logger.warning("No valid authentication found (no OAuth token or Basic auth)")
        return None

    async def _authenticate_jwt(self, token):
        """Authenticate using JWT token from customer tenant"""
        try:
            # Step 1: Unsafe decode to extract tenant ID (no signature check)
            unverified = jwt.decode(token, options={"verify_signature": False})
            tenant_id = unverified.get("tid")

            if not tenant_id:
                logger.warning("JWT missing 'tid' claim")
                return None

            # Step 2: Validate tenant against allowlist
            if tenant_id not in self.allowed_tenants:
                logger.warning(f"Tenant {tenant_id} not in allowlist")
                return None

            logger.info(f"Validating JWT from allowed tenant: {tenant_id}")

            # Step 3: Get or create JWKS client for this tenant
            if tenant_id not in self.jwks_clients:
                jwks_url = f"https://login.microsoftonline.com/{tenant_id}/discovery/v2.0/keys"
                self.jwks_clients[tenant_id] = PyJWKClient(jwks_url)
                logger.info(f"Created JWKS client for tenant: {tenant_id}")

            jwks_client = self.jwks_clients[tenant_id]

            # Step 4: Get signing key and validate JWT
            signing_key = jwks_client.get_signing_key_from_jwt(token)

            # Build issuer for this tenant (support v1.0 and v2.0)
            issuer = [
                f"https://login.microsoftonline.com/{tenant_id}/v2.0",
                f"https://sts.windows.net/{tenant_id}/"
            ]

            claims = jwt.decode(
                token,
                signing_key.key,
                algorithms=["RS256"],
                audience=self.audience,
                issuer=issuer,
                options={
                    "verify_signature": True,
                    "verify_exp": True,
                    "verify_aud": True,
                    "verify_iss": True,
                }
            )

            # Extract user information
            name = claims.get("name", claims.get("preferred_username", "Unknown"))
            email = claims.get("email", claims.get("preferred_username", ""))
            oid = claims.get("oid", claims.get("sub", ""))

            user = AzureADUser(
                name=name,
                email=email,
                oid=oid,
                claims=claims,
                token=token
            )

            logger.info(f"Successfully authenticated via multi-tenant JWT: {user.display_name} from tenant {tenant_id}")

            return AuthCredentials(["authenticated", "jwt"]), user

        except jwt.ExpiredSignatureError:
            logger.warning("JWT token expired")
            return None
        except jwt.InvalidAudienceError:
            logger.warning(f"Invalid audience. Expected: {self.audience}")
            return None
        except jwt.InvalidIssuerError as e:
            logger.warning(f"Invalid issuer: {e}")
            return None
        except jwt.InvalidTokenError as e:
            logger.warning(f"Invalid JWT token: {e}")
            return None
        except Exception as e:
            logger.error(f"Error validating JWT: {e}", exc_info=True)
            return None

    async def _authenticate_client_credentials(self, auth_b64):
        """Authenticate using Basic auth (client credentials)"""
        try:
            # Decode Basic auth: base64(client_id:client_secret)
            decoded = base64.b64decode(auth_b64).decode('utf-8')
            parts = decoded.split(':', 1)

            if len(parts) != 2:
                logger.warning("Invalid Basic auth format")
                return None

            client_id, client_secret = parts

            # Look up client in customer credentials
            if client_id not in self.customer_credentials:
                logger.warning(f"Unknown client ID: {client_id}")
                return None

            customer_info = self.customer_credentials[client_id]

            # Verify secret
            if customer_info.get("secret") != client_secret:
                logger.warning(f"Invalid secret for client: {client_id}")
                return None

            # Create service account user
            user = ServiceAccountUser(
                client_id=client_id,
                tenant_id=customer_info.get("tenant_id", "unknown"),
                name=customer_info.get("name", client_id)
            )

            logger.info(f"Successfully authenticated service account: {user.display_name}")

            return AuthCredentials(["authenticated", "service-account"]), user

        except Exception as e:
            logger.error(f"Error validating client credentials: {e}", exc_info=True)
            return None


class AzureADAuthMiddleware(BaseHTTPMiddleware):
    """Middleware that enforces Azure AD authentication and returns 401 on failure"""

    async def dispatch(self, request: Request, call_next):
        auth_mode = os.getenv("AUTH_MODE", "no-auth")

        # Skip authentication if not in microsoft or hybrid mode
        if auth_mode not in ["microsoft", "hybrid"]:
            return await call_next(request)

        # Skip authentication for health check
        if request.url.path == "/health":
            return await call_next(request)

        # Skip authentication for agent card endpoints (A2A discovery)
        # Per A2A spec, agent cards can be public for non-sensitive information
        if request.url.path in ["/.well-known/agent.json", "/.well-known/agent-card.json"]:
            return await call_next(request)

        # Check if user was authenticated by AuthenticationMiddleware
        if not hasattr(request, "user") or not request.user.is_authenticated:
            logger.warning(f"Unauthorized request to {request.url.path}")
            return JSONResponse(
                status_code=401,
                content={
                    "error": "Unauthorized",
                    "message": "Valid authentication required. Please provide a valid JWT token or Basic auth in the Authorization header.",
                    "auth_mode": auth_mode
                }
            )

        # User is authenticated, proceed
        return await call_next(request)


# ============================================================================
# MSAL Client for OBO Token Exchange (NEW)
# ============================================================================

def init_msal_client():
    """Initialize MSAL confidential client for OBO flow"""
    return ConfidentialClientApplication(
        client_id=os.getenv("AZURE_AD_CLIENT_ID"),
        client_credential=os.getenv("AZURE_AD_CLIENT_SECRET"),
        authority=f"https://login.microsoftonline.com/{os.getenv('AZURE_AD_TENANT_ID')}"
    )


class CloudConfig:
    """Centralized cloud configuration for Power Platform"""

    # Cloud scope mapping
    CLOUD_SCOPES = {
        "usgovernment": "https://api.gov.powerplatform.microsoft.us/.default",
        "usgovernmenthigh": "https://high.api.powerplatform.microsoft.us/.default",
        "dod": "https://api.powerplatform.appsplatform.us/.default",
        "china": "https://api.powerplatform.partner.microsoftonline.cn/.default",
        "public": "https://api.powerplatform.com/.default",
    }

    # Cloud enum mapping
    CLOUD_ENUM_MAP = {
        "usgovernment": PowerPlatformCloud.GOV,
        "gov": PowerPlatformCloud.GOV,
        "usgovernmenthigh": PowerPlatformCloud.HIGH,
        "high": PowerPlatformCloud.HIGH,
        "dod": PowerPlatformCloud.DOD,
        "china": PowerPlatformCloud.MOONCAKE,
        "mooncake": PowerPlatformCloud.MOONCAKE,
        "public": PowerPlatformCloud.PROD,
    }

    @staticmethod
    def get_scope() -> str:
        """Get Power Platform API scope for current cloud configuration"""
        cloud = os.getenv("COPILOT_CLOUD", "public").lower()
        scope = CloudConfig.CLOUD_SCOPES.get(cloud, CloudConfig.CLOUD_SCOPES["public"])

        if cloud not in CloudConfig.CLOUD_SCOPES:
            logger.warning(f"Unknown cloud '{cloud}', defaulting to public cloud scope")
        else:
            logger.info(f"Using Power Platform scope for cloud '{cloud}': {scope}")

        return scope

    @staticmethod
    def get_cloud_enum() -> PowerPlatformCloud:
        """Get PowerPlatformCloud enum for current configuration"""
        cloud = os.getenv("COPILOT_CLOUD", "public").lower()
        cloud_enum = CloudConfig.CLOUD_ENUM_MAP.get(cloud, PowerPlatformCloud.PROD)

        if cloud not in CloudConfig.CLOUD_ENUM_MAP:
            logger.warning(f"Unknown cloud '{cloud}', defaulting to PROD")
        else:
            logger.info(f"Using Power Platform cloud: {cloud_enum}")

        return cloud_enum

    @staticmethod
    def get_agent_type() -> AgentType:
        """Get AgentType enum from configuration"""
        agent_type = os.getenv("COPILOT_AGENT_TYPE", "published").lower()

        if agent_type == "prebuilt":
            return AgentType.PREBUILT

        if agent_type != "published":
            logger.warning(f"Unknown agent type '{agent_type}', defaulting to PUBLISHED")

        return AgentType.PUBLISHED


def exchange_token_for_mcs(user_token: str, user_claims: dict = None) -> str:
    """
    Exchange incoming user token for MCS token using On-Behalf-Of flow.

    Args:
        user_token: The user's access token from the A2A request
        user_claims: Optional JWT claims containing tenant info for cross-tenant OBO

    Returns:
        str: Access token for Copilot Studio API

    Raises:
        Exception: If OBO exchange fails
    """
    # Detect if this is cross-tenant OBO
    tenant_id = os.getenv("AZURE_AD_TENANT_ID")
    if user_claims and "tid" in user_claims:
        customer_tenant_id = user_claims["tid"]
        if customer_tenant_id != tenant_id:
            logger.info(f"Cross-tenant OBO: customer tenant {customer_tenant_id} -> proxy tenant {tenant_id}")
        # Note: We still use proxy's tenant for authority (proxy's credentials)
        # The user_token contains the customer's tenant context

    logger.info("Attempting OBO token exchange for MCS")

    try:
        # Get the appropriate scope based on cloud configuration
        scope = CloudConfig.get_scope()

        msal_app = init_msal_client()
        result = msal_app.acquire_token_on_behalf_of(
            user_assertion=user_token,
            scopes=[scope]
        )

        if "access_token" not in result:
            error_desc = result.get("error_description", "Unknown error")
            error_code = result.get("error", "unknown")
            logger.error(f"OBO failed: {error_code} - {error_desc}")
            raise Exception(f"Failed to exchange token: {error_code}")

        logger.info("OBO token exchange successful")
        return result["access_token"]

    except Exception as e:
        logger.error(f"OBO exchange error: {e}", exc_info=True)
        raise


def get_mcs_token_direct() -> str:
    """
    Get MCS token directly using client credentials (app-only auth).
    This is used in no-auth mode for testing.

    WARNING: This bypasses user context and should only be used for testing!

    Returns:
        str: Access token for Copilot Studio API

    Raises:
        Exception: If token acquisition fails
    """
    logger.info("Getting MCS token with client credentials (no user context)")

    try:
        # Get the appropriate scope based on cloud configuration
        scope = CloudConfig.get_scope()

        msal_app = init_msal_client()
        result = msal_app.acquire_token_for_client(
            scopes=[scope]
        )

        if "access_token" not in result:
            error_desc = result.get("error_description", "Unknown error")
            error_code = result.get("error", "unknown")
            logger.error(f"Client credentials failed: {error_code} - {error_desc}")
            raise Exception(f"Failed to get token: {error_code}")

        logger.info("Client credentials token acquisition successful")
        return result["access_token"]

    except Exception as e:
        logger.error(f"Client credentials error: {e}", exc_info=True)
        raise


# ============================================================================
# Agent Executor: MCS Proxy (NEW - replaces IceCreamAgentExecutor)
# ============================================================================

class MCSProxyExecutor(AgentExecutor):
    """
    Agent executor that proxies A2A requests to Microsoft Copilot Studio.

    This executor:
    1. Extracts user token from the request context
    2. Exchanges it for an MCS token via OBO flow
    3. Maps A2A context_id to MCS conversation_id
    4. Forwards the message to Copilot Studio
    5. Returns the response as an A2A Task
    """

    def __init__(self):
        super().__init__()
        # In-memory state: context_id -> {conversation_id, last_activity}
        self.conversations = {}
        # Conversation TTL in seconds (default: 24 hours)
        self.conversation_ttl = int(os.getenv("CONVERSATION_TTL", "86400"))
        logger.info(f"MCS Proxy Agent initialized (conversation TTL: {self.conversation_ttl}s)")

    def cleanup_expired_conversations(self) -> None:
        """Remove conversations that haven't been active within the TTL period"""
        now = time.time()
        expired = [
            ctx_id for ctx_id, state in self.conversations.items()
            if now - state.get("last_activity", 0) > self.conversation_ttl
        ]

        for ctx_id in expired:
            logger.info(f"Cleaning up expired conversation: {ctx_id}")
            del self.conversations[ctx_id]

        if expired:
            logger.info(f"Cleaned up {len(expired)} expired conversations")

    async def execute(self, context: RequestContext, event_queue: EventQueue) -> None:
        """Execute the A2A request by proxying to MCS"""
        try:
            user_input = context.get_user_input()
            context_id = context.context_id
            task_id = context.task_id

            logger.info(f"Processing A2A request")
            logger.info(f"  Context ID: {context_id}")
            logger.info(f"  Task ID: {task_id}")
            logger.info(f"  User input: {user_input}")

            # Clean up expired conversations periodically
            if len(self.conversations) > 0:
                self.cleanup_expired_conversations()

            # Get or create conversation state
            conv_state = self.conversations.get(context_id)
            if not conv_state:
                # Generate a new conversation ID for Copilot Studio
                new_conv_id = str(uuid.uuid4())
                logger.info(f"Creating new conversation for context: {context_id} with ID: {new_conv_id}")
                conv_state = {
                    "conversation_id": new_conv_id,
                    "last_activity": time.time()
                }
                self.conversations[context_id] = conv_state
            else:
                logger.info(f"Continuing existing conversation: {conv_state['conversation_id']}")
                # Update last activity timestamp
                conv_state["last_activity"] = time.time()

            # Extract user token and claims from request context
            user_token, user_claims = self._extract_user_token(context)

            # Get MCS token
            if user_token:
                # JWT auth: Exchange token for MCS token via OBO (possibly cross-tenant)
                mcs_token = exchange_token_for_mcs(user_token, user_claims)
            else:
                # Service account or no-auth mode: Get token directly with client credentials
                logger.info("Using client credentials for MCS token (service account or no-auth mode)")
                mcs_token = get_mcs_token_direct()

            # Initialize MCS client
            settings = ConnectionSettings(
                environment_id=os.getenv("COPILOT_ENVIRONMENT_ID"),
                agent_identifier=os.getenv("COPILOT_AGENT_IDENTIFIER"),
                cloud=CloudConfig.get_cloud_enum(),
                copilot_agent_type=CloudConfig.get_agent_type(),
                custom_power_platform_cloud=os.getenv("CUSTOM_POWER_PLATFORM_CLOUD")  # Custom cloud URL
            )
            client = CopilotClient(settings, mcs_token)

            # Note: Skipping start_conversation() - ask_question() will auto-create if conversation_id is None
            # This seems to work better with app-only authentication (client credentials)
            conversation_id = conv_state.get("conversation_id")
            logger.info(f"Calling Copilot Studio with conversation ID: {conversation_id}")

            # Collect responses from MCS
            response_text = ""
            async for activity in client.ask_question(user_input, conversation_id):
                logger.debug(f"Received activity type: {activity.type}")

                # Handle different activity types
                if activity.type == ActivityTypes.message:
                    if activity.text:
                        response_text += activity.text
                        logger.debug(f"Accumulated text: {response_text[:100]}...")

                elif activity.type == ActivityTypes.typing:
                    # Log typing indicators but don't accumulate
                    logger.debug("Received typing indicator")

                elif activity.type == ActivityTypes.end_of_conversation:
                    logger.info("Conversation ended by MCS")
                    break

                # Update conversation ID if changed
                if activity.conversation and activity.conversation.id != conv_state["conversation_id"]:
                    conv_state["conversation_id"] = activity.conversation.id
                    logger.info(f"Updated MCS conversation ID: {conv_state['conversation_id']}")

            logger.info(f"MCS response complete. Length: {len(response_text)} characters")

            # If no text was received, provide a default message
            if not response_text:
                response_text = "I received your message but don't have a response at this time."
                logger.warning("No text content received from MCS")

            # Create A2A response message
            response_message = new_agent_text_message(
                text=response_text,
                context_id=context_id,
                task_id=task_id
            )

            # Build history
            history = []
            if context.message:
                history.append(context.message)
            history.append(response_message)

            # Create completed Task
            task = Task(
                id=task_id,
                context_id=context_id,
                status=TaskStatus(
                    state=TaskState.completed,
                    message=response_message
                ),
                history=history
            )

            logger.info("Sending A2A task response")
            await event_queue.enqueue_event(task)
            await event_queue.close()

        except Exception as e:
            logger.error(f"Error in MCS proxy execution: {e}", exc_info=True)

            # Send error task
            error_message = new_agent_text_message(
                text=f"Sorry, I encountered an error: {str(e)}",
                context_id=context.context_id,
                task_id=context.task_id
            )

            error_task = Task(
                id=context.task_id,
                context_id=context.context_id,
                status=TaskStatus(
                    state=TaskState.failed,
                    message=error_message
                ),
                history=[error_message]
            )

            await event_queue.enqueue_event(error_task)
            await event_queue.close()
            raise

    def _extract_user_token(self, context: RequestContext) -> Optional[tuple]:
        """
        Extract user token and claims from request context.

        Returns:
            tuple: (token: str, claims: dict) or (None, None) for service account auth
        """
        auth_mode = os.getenv("AUTH_MODE", "no-auth")

        # If no auth mode, return None (will skip OBO exchange)
        if auth_mode == "no-auth":
            logger.debug("Running in no-auth mode - skipping token extraction")
            return None, None

        # Try to get user from authenticated context (set by middleware)
        if context.call_context and hasattr(context.call_context, 'user'):
            user_proxy = context.call_context.user

            # The user might be wrapped in a proxy, try to get the underlying user
            underlying_user = user_proxy
            if hasattr(user_proxy, '_user'):
                underlying_user = user_proxy._user
            elif hasattr(user_proxy, 'user'):
                underlying_user = user_proxy.user

            # Check auth scope to determine auth method
            if context.call_context and hasattr(context.call_context, 'auth'):
                auth_scopes = context.call_context.auth.scopes

                # Service account authentication - no user token, will use client credentials
                if "service-account" in auth_scopes:
                    if isinstance(underlying_user, ServiceAccountUser):
                        logger.info(f"Service account auth: {underlying_user.display_name}")
                        return None, None

                # JWT authentication - extract token for OBO
                if "jwt" in auth_scopes:
                    if isinstance(underlying_user, AzureADUser):
                        if hasattr(underlying_user, 'token') and underlying_user.token:
                            logger.debug(f"JWT auth: {underlying_user.display_name}")
                            return underlying_user.token, underlying_user.claims

            # Fallback: Try AzureADUser without scope check (backward compatibility)
            if isinstance(underlying_user, AzureADUser):
                # Check if this is an MCS header authentication (agent-to-agent)
                if hasattr(underlying_user, 'claims') and underlying_user.claims.get('source') == 'mcs-headers':
                    logger.info(f"Agent-to-agent call from: {underlying_user.display_name}")
                    logger.info("Using client credentials flow (no OBO) for agent callback")
                    return None, None

                # Normal JWT authentication
                if hasattr(underlying_user, 'token') and underlying_user.token:
                    logger.debug(f"Extracted token from authenticated user: {underlying_user.display_name}")
                    return underlying_user.token, underlying_user.claims

        # Fallback: Try to get token directly from headers
        if context.call_context and hasattr(context.call_context, 'headers'):
            auth_header = context.call_context.headers.get("authorization") or context.call_context.headers.get("Authorization")
            if auth_header:
                parts = auth_header.split()
                if len(parts) == 2 and parts[0].lower() == "bearer":
                    logger.debug("Extracted token from Authorization header")
                    return parts[1], None

        logger.error("Could not extract user token from request")
        raise Exception("No valid authentication token found in request")

    async def cancel(self, context: RequestContext, event_queue: EventQueue) -> None:
        """Handle task cancellation"""
        logger.info(f"Cancelling task {context.task_id}")
        await event_queue.close()


# ============================================================================
# Agent Card Definition
# ============================================================================

skill = AgentSkill(
    id="mcs-proxy",
    name="Copilot Studio Proxy",
    description="Proxy requests to Microsoft Copilot Studio agents",
    tags=["copilot-studio", "proxy", "mcs"],
    examples=[
        "Forward my message to Copilot Studio",
        "Ask the MCS agent a question"
    ],
)

agent_card = AgentCard(
    name="MCS Proxy Agent",
    description="A2A proxy server that forwards requests to Microsoft Copilot Studio agents",
    version="1.0.0",
    url=BASE_URL,
    capabilities=AgentCapabilities(
        streaming=False,  # Phase 1: No streaming
        pushNotifications=False
    ),
    skills=[skill],
    defaultInputModes=["text"],
    defaultOutputModes=["text"],
)


# ============================================================================
# Build Application
# ============================================================================

# Create request handler with MCS proxy executor
request_handler = DefaultRequestHandler(
    agent_executor=MCSProxyExecutor(),
    task_store=InMemoryTaskStore(),
)

# Create A2A server
server = A2AStarletteApplication(
    agent_card=agent_card,
    http_handler=request_handler,
)

# Build ASGI application
app = server.build()


# ============================================================================
# Add Middleware
# ============================================================================

# Add authentication middleware (BEFORE request logging)
# Note: Middleware runs in LIFO order (last added runs first)
auth_mode = os.getenv("AUTH_MODE", "no-auth")
if auth_mode == "microsoft":
    logger.info("Enabling Azure AD authentication (single-tenant)")
    # Add our enforcement middleware FIRST (runs last, after auth is set)
    app.add_middleware(AzureADAuthMiddleware)
    # Add Starlette AuthenticationMiddleware SECOND (runs first, sets request.user)
    app.add_middleware(AuthenticationMiddleware, backend=AzureADAuthBackend())
elif auth_mode == "hybrid":
    logger.info("Enabling hybrid authentication (multi-tenant)")
    # Add our enforcement middleware FIRST (runs last, after auth is set)
    app.add_middleware(AzureADAuthMiddleware)
    # Add Starlette AuthenticationMiddleware SECOND (runs first, sets request.user)
    app.add_middleware(AuthenticationMiddleware, backend=MultiTenantAuthBackend())
else:
    logger.info("Running in no-auth mode (authentication disabled)")
    logger.warning("WARNING: No authentication enabled! Only use for local testing.")

# Add request logging middleware for debugging
app.add_middleware(RequestLoggingMiddleware)


# ============================================================================
# Health Check Endpoint
# ============================================================================

async def health_check(request):
    """Health check endpoint"""
    return JSONResponse({
        "status": "healthy",
        "service": "mcs-proxy-agent",
        "version": "1.0.0",
        "auth_mode": os.getenv("AUTH_MODE", "no-auth"),
        "copilot_environment": os.getenv("COPILOT_ENVIRONMENT_ID", "not-configured"),
        "copilot_agent": os.getenv("COPILOT_AGENT_IDENTIFIER", "not-configured")
    })

app.add_route("/health", health_check, methods=["GET"])


# ============================================================================
# Main Entry Point
# ============================================================================

if __name__ == "__main__":
    import uvicorn

    logger.info(f"Starting MCS Proxy Agent on {BASE_URL}")
    logger.info("This agent proxies A2A requests to Microsoft Copilot Studio")
    logger.info(f"Authentication mode: {os.getenv('AUTH_MODE', 'no-auth')}")

    if auth_mode == "no-auth":
        logger.warning("=" * 80)
        logger.warning("WARNING: Running without authentication!")
        logger.warning("This should only be used for local testing.")
        logger.warning("Set AUTH_MODE=microsoft for production use.")
        logger.warning("=" * 80)

    uvicorn.run(
        "proxy:app",
        host="0.0.0.0",
        port=PORT,
        log_level=os.getenv("LOG_LEVEL", "INFO").lower(),
        reload=True  # Enable auto-reload for development
    )
