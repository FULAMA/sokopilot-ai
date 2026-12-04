export interface RpcError {
  message?: string;
}

export interface RpcResult {
  data: unknown;
  error: RpcError | null;
}

export interface RpcClient {
  rpc(name: string, args: Record<string, unknown>): Promise<RpcResult>;
}

export interface WorkerSummary {
  claimed: number;
  processed: number;
  retried: number;
  deadLettered: number;
  staleLeases: number;
  retryErrors: number;
}

interface Delivery {
  delivery_id: string;
  event_id: string;
  org_id: string;
  subscriber_module: string;
  event_type: string;
  event_version: number;
  attempt: number;
  lock_token: string;
}

const MAX_ATTEMPTS = 8;
const LEASE_SECONDS = 300;
const BATCH_SIZE = 25;

async function scheduleRetry(
  client: RpcClient,
  delivery: Delivery,
  errorCode: string,
  summary: WorkerSummary,
): Promise<void> {
  const { data, error } = await client.rpc("retry_module_event_delivery", {
    p_delivery_id: delivery.delivery_id,
    p_lock_token: delivery.lock_token,
    p_error_code: errorCode,
    p_max_attempts: MAX_ATTEMPTS,
  });

  if (error) {
    summary.retryErrors += 1;
    return;
  }

  if (data === "dead_letter") {
    summary.deadLettered += 1;
  } else if (data === "failed") {
    summary.retried += 1;
  } else {
    // A stale lease is not ours to mutate. Another worker may have reclaimed it.
    summary.staleLeases += 1;
  }
}

export async function processBatch(client: RpcClient): Promise<WorkerSummary> {
  const summary: WorkerSummary = {
    claimed: 0,
    processed: 0,
    retried: 0,
    deadLettered: 0,
    staleLeases: 0,
    retryErrors: 0,
  };

  const { data, error } = await client.rpc("claim_module_event_deliveries", {
    p_limit: BATCH_SIZE,
    p_lease_seconds: LEASE_SECONDS,
  });

  if (error || !Array.isArray(data)) {
    throw new Error("CLAIM_FAILED");
  }

  const deliveries = data as Delivery[];
  summary.claimed = deliveries.length;

  for (const delivery of deliveries) {
    let consumerRpc: string | null = null;

    if (
      delivery.subscriber_module === "finance" &&
      delivery.event_type === "sales.deal.won" &&
      delivery.event_version === 1
    ) {
      consumerRpc = "consume_sales_deal_won";
    } else if (
      delivery.subscriber_module === "sales" &&
      delivery.event_type === "crm.lead.qualified" &&
      delivery.event_version === 1
    ) {
      consumerRpc = "consume_crm_lead_qualified";
    }

    if (!consumerRpc) {
      await scheduleRetry(client, delivery, "UNSUPPORTED_CONSUMER", summary);
      continue;
    }

    const consumed = await client.rpc(consumerRpc, {
      p_delivery_id: delivery.delivery_id,
      p_lock_token: delivery.lock_token,
    });

    if (consumed.error) {
      await scheduleRetry(client, delivery, "CONSUMER_RPC_FAILED", summary);
      continue;
    }

    if (consumed.data === true) {
      // The database consumer atomically commits its business record and acknowledges the lease.
      summary.processed += 1;
    } else {
      // The lease is stale or was already acknowledged. Never retry with an old token.
      summary.staleLeases += 1;
    }
  }

  return summary;
}
