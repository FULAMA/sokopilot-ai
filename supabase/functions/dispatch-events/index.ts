/// <reference lib="deno.ns" />

import { createSupabaseContext } from "@supabase/server";
import { processBatch, type RpcClient } from "../_shared/event-worker.ts";

Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method !== "POST") {
    return Response.json({ error: "METHOD_NOT_ALLOWED" }, { status: 405 });
  }

  const { data: context, error } = await createSupabaseContext(request, {
    auth: "secret:worker",
  });

  if (error || !context?.supabaseAdmin) {
    return Response.json({ error: "UNAUTHORIZED" }, { status: 401 });
  }

  try {
    const summary = await processBatch(
      context.supabaseAdmin as unknown as RpcClient,
    );

    return Response.json({ ok: true, ...summary }, { status: 200 });
  } catch {
    // Do not expose database messages, event payloads, or tenant data in HTTP responses.
    console.error("event_worker_failed", { code: "CLAIM_FAILED" });
    return Response.json({ error: "WORKER_UNAVAILABLE" }, { status: 503 });
  }
});
