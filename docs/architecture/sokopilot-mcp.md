# SokoPilot MCP server

The `sokopilot-mcp` Supabase Edge Function exposes a remote MCP endpoint over Streamable HTTP with JSON responses.

## Current tool surface

- `list_my_organizations()`: discover organizations where the caller has an active membership, including IDs and membership roles.
- `get_organization_context(organization_id)`: read-only organization profile, the caller's active membership role, configured business sectors, and enabled modules.

## Security model

- Every MCP request requires a valid Supabase user JWT in the `Authorization: Bearer <access_token>` header.
- Authentication is verified with `createSupabaseContext(..., { auth: "user" })`.
- All database reads use `context.supabase`, the caller-scoped client. The service-role client is never used.
- Row Level Security remains the tenant boundary. The requested organization must also have an active membership for the caller.
- The endpoint exposes no write tools, secrets, raw database errors, or customer records.
- A new MCP server and stateless web-standard Streamable HTTP transport are created per request to isolate caller context. JSON response mode avoids long-lived SSE streams in the Edge Function runtime.

## Endpoint

After deployment to a Supabase project:

```text
https://<project-ref>.supabase.co/functions/v1/sokopilot-mcp
```

The Edge Function's platform JWT verification remains enabled (the default). The request must include a valid user access token. Do not use a Supabase service-role key as the MCP credential.

## Local checks

```bash
deno fmt --check supabase/functions
deno lint supabase/functions
deno check supabase/functions/sokopilot-mcp/index.ts
deno check supabase/functions/_shared/event-worker_test.ts
deno test supabase/functions/_shared/event-worker_test.ts
```

## Deployment status

This code is not deployed by the repository change. Before deployment, the owner must select and configure the intended Supabase project, verify the project migrations, and deploy the Edge Function. No hosted database or secrets are changed by this branch.

## ChatGPT connection status

The endpoint is MCP-compatible, but direct ChatGPT connectivity is not yet complete. ChatGPT custom MCP connections require a supported ChatGPT workspace/plan and a compatible authentication flow. This first iteration accepts a Supabase user JWT; an OAuth authorization-code flow with refresh-token support is a separate integration task and must be implemented before a frictionless user connection can be offered.
