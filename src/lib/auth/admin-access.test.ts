import { describe, expect, it } from "vitest";
import { resolveAdminAccess } from "./admin-access";

const activeProfile = {
  email: "admin@example.invalid",
  isActive: true,
  mfaRequired: false,
};

describe("resolveAdminAccess", () => {
  it("rejects anonymous users and users without an active admin profile", () => {
    expect(
      resolveAdminAccess({
        isAnonymous: true,
        profile: activeProfile,
        currentAal: "aal1",
        verifiedTotpFactorId: null,
      }),
    ).toEqual({ status: "forbidden" });

    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: null,
        currentAal: "aal1",
        verifiedTotpFactorId: null,
      }),
    ).toEqual({ status: "forbidden" });

    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: { ...activeProfile, isActive: false },
        currentAal: "aal2",
        verifiedTotpFactorId: "factor-1",
      }),
    ).toEqual({ status: "forbidden" });
  });

  it("requires enrollment when an MFA-required admin has no verified TOTP factor", () => {
    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: { ...activeProfile, mfaRequired: true },
        currentAal: "aal1",
        verifiedTotpFactorId: null,
      }),
    ).toEqual({
      status: "mfa_required",
      email: activeProfile.email,
      needsEnrollment: true,
      factorId: null,
    });
  });

  it("requires a challenge when a verified factor exists but the session is AAL1", () => {
    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: { ...activeProfile, mfaRequired: true },
        currentAal: "aal1",
        verifiedTotpFactorId: "factor-1",
      }),
    ).toEqual({
      status: "mfa_required",
      email: activeProfile.email,
      needsEnrollment: false,
      factorId: "factor-1",
    });
  });

  it("authorizes an MFA-required admin only at AAL2", () => {
    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: { ...activeProfile, mfaRequired: true },
        currentAal: "aal2",
        verifiedTotpFactorId: "factor-1",
      }),
    ).toEqual({
      status: "authorized",
      email: activeProfile.email,
      mfaRequired: true,
      mfaSatisfied: true,
    });
  });

  it("allows an active admin whose profile does not require MFA at AAL1", () => {
    expect(
      resolveAdminAccess({
        isAnonymous: false,
        profile: activeProfile,
        currentAal: "aal1",
        verifiedTotpFactorId: null,
      }),
    ).toEqual({
      status: "authorized",
      email: activeProfile.email,
      mfaRequired: false,
      mfaSatisfied: false,
    });
  });
});
