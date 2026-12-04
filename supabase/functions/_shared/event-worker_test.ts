/// <reference lib="deno.ns" />

import {
  processBatch,
  type RpcClient,
  type RpcResult,
} from "./event-worker.ts";

function assertEquals(actual: unknown, expected: unknown): void {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `Expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

type Call = { name: string; args: Record<string, unknown> };

function mockClient(
  responses: Record<string, RpcResult[]>,
  calls: Call[],
): RpcClient {
  return {
    rpc(name, args) {
      calls.push({ name, args });
      const queue = responses[name] ?? [];
      const result = queue.shift();
      if (!result) {
        return Promise.reject(new Error("Unexpected RPC: " + name));
      }
      return Promise.resolve(result);
    },
  };
}

const baseDelivery = {
  delivery_id: "delivery-1",
  event_id: "event-1",
  org_id: "org-1",
  subscriber_module: "finance",
  event_type: "sales.deal.won",
  event_version: 1,
  attempt: 1,
  lock_token: "lease-1",
};

Deno.test("routes a supported event to its transactional consumer", async () => {
  const calls: Call[] = [];
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [baseDelivery], error: null }],
      consume_sales_deal_won: [{ data: true, error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.claimed, 1);
  assertEquals(result.processed, 1);
  assertEquals(calls.map((call) => call.name), [
    "claim_module_event_deliveries",
    "consume_sales_deal_won",
  ]);
});

Deno.test("routes CRM qualification to Sales", async () => {
  const calls: Call[] = [];
  const delivery = {
    ...baseDelivery,
    subscriber_module: "sales",
    event_type: "crm.lead.qualified",
  };
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [delivery], error: null }],
      consume_crm_lead_qualified: [{ data: true, error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.processed, 1);
  assertEquals(calls.map((call) => call.name), [
    "claim_module_event_deliveries",
    "consume_crm_lead_qualified",
  ]);
});

Deno.test("routes CRM qualification to the governed Automation executor", async () => {
  const calls: Call[] = [];
  const delivery = {
    ...baseDelivery,
    subscriber_module: "automations",
    event_type: "crm.lead.qualified",
  };
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [delivery], error: null }],
      consume_automation_crm_lead_qualified: [{ data: true, error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.processed, 1);
  assertEquals(result.retried, 0);
  assertEquals(calls.map((call) => call.name), [
    "claim_module_event_deliveries",
    "consume_automation_crm_lead_qualified",
  ]);
});

Deno.test("retries a failed consumer without acknowledging its delivery", async () => {
  const calls: Call[] = [];
  const delivery = {
    ...baseDelivery,
    subscriber_module: "automations",
    event_type: "crm.lead.qualified",
  };
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [delivery], error: null }],
      consume_automation_crm_lead_qualified: [{
        data: null,
        error: { message: "internal" },
      }],
      retry_module_event_delivery: [{ data: "failed", error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.retried, 1);
  assertEquals(result.processed, 0);
  assertEquals(calls[2].args.p_error_code, "CONSUMER_RPC_FAILED");
});

Deno.test("retries unsupported event contracts without calling a consumer", async () => {
  const calls: Call[] = [];
  const delivery = { ...baseDelivery, event_type: "unknown.event" };
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [delivery], error: null }],
      retry_module_event_delivery: [{ data: "dead_letter", error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.deadLettered, 1);
  assertEquals(
    calls.some((call) => call.name.startsWith("consume_")),
    false,
  );
});

Deno.test("does not retry a stale lease", async () => {
  const calls: Call[] = [];
  const client = mockClient(
    {
      claim_module_event_deliveries: [{ data: [baseDelivery], error: null }],
      consume_sales_deal_won: [{ data: false, error: null }],
    },
    calls,
  );
  const result = await processBatch(client);
  assertEquals(result.staleLeases, 1);
  assertEquals(
    calls.some((call) => call.name === "retry_module_event_delivery"),
    false,
  );
});

Deno.test("fails closed when claiming the queue fails", async () => {
  const calls: Call[] = [];
  const client = mockClient(
    {
      claim_module_event_deliveries: [{
        data: null,
        error: { message: "internal" },
      }],
    },
    calls,
  );
  let errorCode = "";
  try {
    await processBatch(client);
  } catch (error) {
    errorCode = error instanceof Error ? error.message : "";
  }
  assertEquals(errorCode, "CLAIM_FAILED");
});
