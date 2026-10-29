type RpcError = { code?: string } | null;
type RpcResult = { error: RpcError };

const IDEMPOTENCY_RACE_CODES = new Set(["23505", "40001", "55000"]);

export function isIdempotencyRace(error: RpcError): boolean {
  return Boolean(error?.code && IDEMPOTENCY_RACE_CODES.has(error.code));
}

export async function retryIdempotentRpc<T extends RpcResult>(operation: () => PromiseLike<T>): Promise<T> {
  const first = await operation();
  if (!isIdempotencyRace(first.error)) return first;
  return operation();
}
