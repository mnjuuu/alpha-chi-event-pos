import { describe, expect, it } from "vitest";
import {
  parseAdminLoginInput,
  parseMfaVerifyInput,
  parseTotpCode,
} from "./admin-auth-input";

describe("parseAdminLoginInput", () => {
  it("normalizes an email without modifying the password", () => {
    expect(
      parseAdminLoginInput({ email: "  Admin@Example.COM ", password: " secret " }),
    ).toEqual({ email: "admin@example.com", password: " secret " });
  });

  it("rejects malformed and oversized input", () => {
    expect(parseAdminLoginInput(null)).toBeNull();
    expect(parseAdminLoginInput({ email: "admin", password: "secret" })).toBeNull();
    expect(parseAdminLoginInput({ email: "a@example.com", password: "" })).toBeNull();
    expect(
      parseAdminLoginInput({ email: "a@example.com", password: "x".repeat(1025) }),
    ).toBeNull();
  });
});

describe("parseTotpCode", () => {
  it("accepts exactly six ASCII digits", () => {
    expect(parseTotpCode({ code: "008123" })).toBe("008123");
  });

  it("rejects missing, short, long, and non-numeric codes", () => {
    expect(parseTotpCode({})).toBeNull();
    expect(parseTotpCode({ code: "12345" })).toBeNull();
    expect(parseTotpCode({ code: "1234567" })).toBeNull();
    expect(parseTotpCode({ code: "12a456" })).toBeNull();
  });
});

describe("parseMfaVerifyInput", () => {
  it("accepts an enrollment factor UUID with the TOTP code", () => {
    expect(
      parseMfaVerifyInput({
        code: "123456",
        factorId: "123e4567-e89b-42d3-a456-426614174000",
      }),
    ).toEqual({
      code: "123456",
      factorId: "123e4567-e89b-42d3-a456-426614174000",
    });
  });

  it("allows the server to select an existing verified factor", () => {
    expect(parseMfaVerifyInput({ code: "123456" })).toEqual({
      code: "123456",
      factorId: null,
    });
  });

  it("rejects an invalid factor identifier", () => {
    expect(parseMfaVerifyInput({ code: "123456", factorId: "other-user-factor" })).toBeNull();
  });
});
