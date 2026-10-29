import { describe, expect, it } from "vitest";
import { parseExpenseCorrection, parseExpenseCreate } from "./expense-input";

describe("expense input", () => {
  it("normalizes a valid expense", () => {
    expect(parseExpenseCreate({ description: "  행사 소모품  ", amount: 12000, incurredAt: "2026-10-29T10:00:00+09:00", idempotencyKey: "expense-create-1" }))
      .toMatchObject({ description: "행사 소모품", amount: 12000 });
  });
  it("rejects zero and malformed expense input", () => {
    expect(parseExpenseCreate({ description: "x", amount: 0, incurredAt: "bad", idempotencyKey: "short" })).toBeNull();
  });
  it("accepts correction and cancellation separately", () => {
    const base = { expenseId: "99100000-0000-4000-8000-000000000001", reason: "금액 정정", idempotencyKey: "expense-correct-1" };
    expect(parseExpenseCorrection({ ...base, newAmount: 9000 })?.newAmount).toBe(9000);
    expect(parseExpenseCorrection({ ...base, newAmount: null })?.newAmount).toBeNull();
  });
});
