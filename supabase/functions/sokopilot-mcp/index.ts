/// <reference lib="deno.ns" />

import { withOAuthProtectedResource, withSupabase } from "@supabase/server";
import { pipeline } from "@supabase/middleware";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import { z } from "zod";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, content-type, mcp-session-id, mcp-protocol-version, last-event-id",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "mcp-session-id, mcp-protocol-version",
  "Vary": "Origin",
};

function withCors(response: Response): Response {
  const headers = new Headers(response.headers);
  for (const [key, value] of Object.entries(CORS_HEADERS)) {
    headers.set(key, value);
  }

  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

function jsonError(message: string, status: number): Response {
  return withCors(
    Response.json({ error: message }, {
      status,
      headers: { "Cache-Control": "no-store" },
    }),
  );
}

Deno.serve(
  pipeline(
    [withOAuthProtectedResource(), withSupabase({ auth: "user" })],
    async (request: Request, { supabase }): Promise<Response> => {
      if (request.method === "OPTIONS") {
        return withCors(new Response(null, { status: 204 }));
      }

      if (request.method !== "POST") {
        return jsonError("METHOD_NOT_ALLOWED", 405);
      }

      // withSupabase verifies the OAuth/Supabase user token and supplies an
      // RLS-scoped client. Never use the service-role client in this endpoint.
      const server = new McpServer({
        name: "sokopilot-mcp",
        version: "0.1.0",
      });

      server.tool(
        "list_my_organizations",
        "List the organizations where the authenticated user has an active membership. Returns organization IDs that can be passed to get_organization_context. This tool is read-only.",
        {},
        async () => {
          const db = supabase;
          const { data: memberships, error: membershipsError } = await db
            .from("organization_memberships")
            .select("org_id,role")
            .eq("is_active", true);

          if (membershipsError) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization list is temporarily unavailable.",
              }],
            };
          }

          if (!memberships?.length) {
            return {
              content: [{ type: "text" as const, text: JSON.stringify([]) }],
            };
          }

          const organizationIds = memberships.map(
            (membership: { org_id: string }) => membership.org_id,
          );
          const { data: organizations, error: organizationsError } = await db
            .from("organizations")
            .select("id,name,slug,city,country_code,timezone,default_currency")
            .in("id", organizationIds);

          if (organizationsError) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization list is temporarily unavailable.",
              }],
            };
          }

          const rolesByOrganization = new Map(
            memberships.map((membership: { org_id: string; role: string }) => [
              membership.org_id,
              membership.role,
            ]),
          );

          const result = (organizations ?? []).map((organization: {
            id: string;
            name: string;
            slug: string;
            city: string;
            country_code: string;
            timezone: string;
            default_currency: string;
          }) => ({
            ...organization,
            membership_role: rolesByOrganization.get(organization.id),
          }));

          return {
            content: [{ type: "text" as const, text: JSON.stringify(result) }],
          };
        },
      );

      server.tool(
        "get_organization_context",
        "Read the authenticated user's organization profile, active business sectors, and enabled modules. The caller must be an active member of the requested organization. This tool is read-only.",
        {
          organization_id: z.string().uuid().describe(
            "UUID of an organization the authenticated user actively belongs to.",
          ),
        },
        async ({ organization_id }: { organization_id: string }) => {
          const db = supabase;

          const { data: membership, error: membershipError } = await db
            .from("organization_memberships")
            .select("role,is_active")
            .eq("org_id", organization_id)
            .maybeSingle();

          if (membershipError || !membership?.is_active) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization not found or access denied.",
              }],
            };
          }

          const { data: organization, error: organizationError } = await db
            .from("organizations")
            .select(
              "id,name,slug,city,country_code,timezone,default_currency,created_at",
            )
            .eq("id", organization_id)
            .maybeSingle();

          if (organizationError || !organization) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization not found or access denied.",
              }],
            };
          }

          const [
            { data: sectorLinks, error: sectorsError },
            { data: moduleLinks, error: modulesError },
          ] = await Promise.all([
            db.from("organization_sectors")
              .select("sector_code,is_primary")
              .eq("org_id", organization_id),
            db.from("organization_modules")
              .select("module_code")
              .eq("org_id", organization_id)
              .eq("is_enabled", true),
          ]);

          if (sectorsError || modulesError) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization context is temporarily unavailable.",
              }],
            };
          }

          const sectorCodes = (sectorLinks ?? []).map(
            (sector: { sector_code: string }) => sector.sector_code,
          );
          const moduleCodes = (moduleLinks ?? []).map(
            (module: { module_code: string }) => module.module_code,
          );

          const [
            { data: sectors, error: sectorCatalogError },
            { data: modules, error: moduleCatalogError },
          ] = await Promise.all([
            sectorCodes.length
              ? db.from("business_sectors")
                .select("code,name,description")
                .in("code", sectorCodes)
              : Promise.resolve({ data: [], error: null }),
            moduleCodes.length
              ? db.from("business_modules")
                .select("code,name,module_group,description,is_core")
                .in("code", moduleCodes)
              : Promise.resolve({ data: [], error: null }),
          ]);

          if (sectorCatalogError || moduleCatalogError) {
            return {
              isError: true,
              content: [{
                type: "text" as const,
                text: "Organization context is temporarily unavailable.",
              }],
            };
          }

          const primarySectorCode = (sectorLinks ?? []).find(
            (sector: { sector_code: string; is_primary: boolean }) =>
              sector.is_primary,
          )?.sector_code;

          const result = {
            organization,
            membership: { role: membership.role, active: membership.is_active },
            sectors: (sectors ?? []).map((sector: {
              code: string;
              name: string;
              description: string;
            }) => ({
              ...sector,
              is_primary: sector.code === primarySectorCode,
            })),
            enabled_modules: modules ?? [],
          };

          return {
            content: [{
              type: "text" as const,
              text: JSON.stringify(result),
            }],
          };
        },
      );

      // A fresh server and transport are created for every request. This avoids
      // reusing a stateless transport across HTTP requests and keeps tenant context
      // isolated to the authenticated request.
      const transport = new WebStandardStreamableHTTPServerTransport({
        sessionIdGenerator: undefined,
        enableJsonResponse: true,
      });

      try {
        await server.connect(transport);
        return withCors(await transport.handleRequest(request));
      } catch {
        console.error("sokopilot_mcp_request_failed");
        return jsonError("MCP_REQUEST_FAILED", 500);
      }
    },
  ),
);
