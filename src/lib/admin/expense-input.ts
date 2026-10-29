const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const object = (value: unknown): value is Record<string, unknown> => Boolean(value) && typeof value === "object" && !Array.isArray(value);
const key = (value: unknown): value is string => typeof value === "string" && value.length >= 8 && value.length <= 200;

export function parseExpenseCreate(value: unknown) {
  if (!object(value) || typeof value.description !== "string" || !Number.isInteger(value.amount)
    || typeof value.incurredAt !== "string" || !key(value.idempotencyKey)) return null;
  const description = value.description.trim();
  const occurred = new Date(value.incurredAt);
  if (description.length < 2 || description.length > 200 || Number(value.amount) <= 0
    || Number(value.amount) > 100_000_000 || Number.isNaN(occurred.getTime())) return null;
  return { description, amount: Number(value.amount), incurredAt: occurred.toISOString(), idempotencyKey: value.idempotencyKey };
}

export function parseExpenseCorrection(value: unknown) {
  if (!object(value) || typeof value.expenseId !== "string" || !UUID.test(value.expenseId)
    || typeof value.reason !== "string" || !key(value.idempotencyKey)) return null;
  const reason = value.reason.trim();
  const newAmount = value.newAmount === null ? null : Number(value.newAmount);
  if (reason.length < 2 || reason.length > 200 || (newAmount !== null
    && (!Number.isInteger(newAmount) || newAmount <= 0 || newAmount > 100_000_000))) return null;
  return { expenseId: value.expenseId, newAmount, reason, idempotencyKey: value.idempotencyKey };
}
