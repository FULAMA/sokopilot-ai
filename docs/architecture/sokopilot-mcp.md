# SokoPilot MCP server

The `sokopilot-mcp` Supabase Edge Function exposes a remote MCP endpoint over Streamable HTTP with JSON responses.

## Current tool surface

- `list_my_organizations()`: discover organizations where the caller has an active membership, including IDs and membership roles.
- `get_organization_context(organization_id)`: read-only organization profile, the caller's active membership role, configured business sectors, and enabled modules.

## Authentication and security model

- MCP authorization uses Supabase Auth as the OAuth 2.1 authorization server.
- `withOAuthProtectedResource()` publishes RFC 9728 protected-resource metadata and adds the `WWW-Authenticate` challenge needed by MCP clients.
- `withSupabase({ auth: "user" })` validates each bearer token and provides an RLS-scoped Supabase client.
- The Edge Function sets `verify_jwt = false` only because the Supabase gateway's legacy JWT gate must not pre-empt OAuth-aware validation. Authentication is still mandatory inside `withSupabase`; unauthenticated requests are rejected.
- All database reads use the caller-scoped client. The service-role client is never used.
- Row Level Security remains the tenant boundary. Each requested organization must also have an active membership for the caller.
- OAuth scopes are not database permissions. Keep data access constrained by RLS and keep MCP tools read-only until a separately reviewed authorization model exists.
- A new MCP server and stateless web-standard Streamable HTTP transport are created per request to isolate caller context. JSON response mode avoids long-lived SSE streams in the Edge Function runtime.
- Require explicit user consent for OAuth clients, review registered clients, and validate redirect URIs. Prefer asymmetric JWT signing keys (ES256 or RS256) for OAuth deployments.

## Endpoint

After deployment to a Supabase project:

```text
https://<project-ref>.supabase.co/functions/v1/sokopilot-mcp
```

MCP clients discover the authorization server through the protected-resource metadata returned by the endpoint. The Supabase Auth issuer is:

```text
https://<project-ref>.supabase.co/auth/v1
```

Supabase Auth discovery is available at:

```text
https://<project-ref>.supabase.co/.well-known/oauth-authorization-server/auth/v1
```

## Remaining OAuth setup

The following project-level setup is intentionally not performed by this repository change:

1. Enable OAuth 2.1 Server in Supabase Authentication settings.
2. Configure an authorization/consent route on the frontend's real public origin. The page must authenticate the user, display the OAuth client name and requested scopes, and explicitly approve or deny the request using Supabase Auth's OAuth authorization methods.
3. Set the Supabase Auth Site URL to that frontend origin and configure the authorization path (for example, `/oauth/consent`).
4. Enable dynamic client registration only with explicit consent required and redirect URI validation.
5. Configure an asymmetric JWT signing key and test OAuth-issued tokens against the MCP endpoint and existing RLS policies.
6. Deploy only after the project owner confirms the target Supabase project and its migration state.

The main application remains a local-storage demonstration. A dedicated `/oauth/consent` React route now exists on this branch. It authenticates with Supabase Auth using the project's public publishable key, keeps the short-lived session in `sessionStorage`, refreshes it when needed, retrieves the authorization request, and submits explicit approve/deny decisions. The route does not read or write business data. The production host must serve the SPA entry point for `/oauth/consent` (rewrite/fallback to `index.html`) before it can be used as the OAuth Site URL. The login screen currently supports email/password; add and test other identity providers separately if required.

## Frontend consent route

- Route: `/oauth/consent?authorization_id=<id>`.
- Configure `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` from `.env.example`.
- Only the public publishable key may be exposed in the browser. Never use `service_role` or secret keys in `VITE_*` variables.
- The page uses Supabase Auth's documented endpoints: password token, refresh token, `GET /oauth/authorizations/{id}`, and `POST /oauth/authorizations/{id}/consent`.
- OAuth login tokens are stored in `sessionStorage`, not the app's local demo repository. Passwords are not persisted.
- The page clearly displays the requesting client, redirect URI, requested standard scopes, the two current read-only MCP capabilities, and the absence of write tools.
- OAuth standard scopes are identity claims, not custom MCP permissions. RLS remains the data authorization boundary.
- Dynamic client registration remains disabled by default; enable it only after a review of client approval and redirect URI restrictions.

## Local checks

```bash
deno fmt --check supabase/functions
deno lint supabase/functions
deno check supabase/functions/sokopilot-mcp/index.ts
deno check supabase/functions/_shared/event-worker_test.ts
deno test supabase/functions/_shared/event-worker_test.ts
```

## Deployment status

This code is not deployed. No hosted database, OAuth settings, secrets, or production data are changed by this branch.
