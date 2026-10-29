import { describe, expect, it } from "vitest";
import { isIdempotencyRace, retryIdempotentRpc } from "./idempotent-rpc";

describe("idempotent RPC retry", () => {
  it("retries one serialization, state, or unique-key race", async () => {
    for (const code of ["23505", "40001", "55000"]) {
      let calls = 0;
      const result = await retryIdempotentRpc(async () => {
        calls += 1;
        return calls === 1 ? { error: { code }, data: null } : { error: null, data: "existing" };
      });
      expect(calls).toBe(2);
      expect(result).toEqual({ error: null, data: "existing" });
    }
  });

  it("does not retry validation, permission, or successful results", async () => {
    expect(isIdempotencyRace({ code: "22023" })).toBe(false);
    for (const error of [null, { code: "22023" }, { code: "42501" }]) {
      let calls = 0;
      await retryIdempotentRpc(async () => {
        calls += 1;
        return { error, data: null };
      });
      expect(calls).toBe(1);
    }
  });
});
