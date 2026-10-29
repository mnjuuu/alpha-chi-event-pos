import bcrypt from "bcryptjs";
import { describe, expect, it } from "vitest";
import {
  getStaffCodeLookup,
  parseStaffLoginInput,
  staffSessionExpiry,
  verifyStaffCredentials,
} from "./staff-login";

describe("staff login primitives", () => {
  it("preserves a three-digit code with a leading zero as a string", () => {
    const parsed = parseStaffLoginInput({ accessCode: "shared", personalCode: "007" });
    expect(parsed?.personalCode).toBe("007");
    expect(getStaffCodeLookup(parsed?.personalCode ?? "")).toHaveLength(64);
  });

  it("rejects malformed personal codes", () => {
    expect(parseStaffLoginInput({ accessCode: "shared", personalCode: "7" })).toBeNull();
    expect(parseStaffLoginInput({ accessCode: "shared", personalCode: "abcd" })).toBeNull();
  });

  it("requires both the shared code and the bcrypt personal-code match", async () => {
    const personalCodeHash = await bcrypt.hash("007", 4);
    await expect(
      verifyStaffCredentials({
        providedAccessCode: "shared",
        expectedAccessCode: "shared",
        providedPersonalCode: "007",
        storedPersonalCodeHash: personalCodeHash,
        staffIsActive: true,
      }),
    ).resolves.toBe(true);
    await expect(
      verifyStaffCredentials({
        providedAccessCode: "wrong",
        expectedAccessCode: "shared",
        providedPersonalCode: "007",
        storedPersonalCodeHash: personalCodeHash,
        staffIsActive: true,
      }),
    ).resolves.toBe(false);
  });

  it("expires staff authorization after eight hours", () => {
    const now = new Date("2026-10-30T09:00:00.000Z");
    expect(staffSessionExpiry(now).toISOString()).toBe("2026-10-30T17:00:00.000Z");
  });
});
