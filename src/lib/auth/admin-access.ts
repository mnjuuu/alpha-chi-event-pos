export type AdminAccessInput = {
  isAnonymous: boolean;
  profile: {
    email: string;
    isActive: boolean;
    mfaRequired: boolean;
  } | null;
  currentAal: "aal1" | "aal2" | null;
  verifiedTotpFactorId: string | null;
};

export type AdminAccessDecision =
  | { status: "forbidden" }
  | {
      status: "mfa_required";
      email: string;
      needsEnrollment: boolean;
      factorId: string | null;
    }
  | {
      status: "authorized";
      email: string;
      mfaRequired: boolean;
      mfaSatisfied: boolean;
    };

export function resolveAdminAccess(input: AdminAccessInput): AdminAccessDecision {
  if (input.isAnonymous || !input.profile?.isActive) {
    return { status: "forbidden" };
  }

  if (input.profile.mfaRequired && input.currentAal !== "aal2") {
    return {
      status: "mfa_required",
      email: input.profile.email,
      needsEnrollment: !input.verifiedTotpFactorId,
      factorId: input.verifiedTotpFactorId,
    };
  }

  return {
    status: "authorized",
    email: input.profile.email,
    mfaRequired: input.profile.mfaRequired,
    mfaSatisfied: input.currentAal === "aal2",
  };
}
