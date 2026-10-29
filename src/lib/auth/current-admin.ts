import "server-only";
import { resolveAdminAccess } from "@/lib/auth/admin-access";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export type CurrentAdmin = {
  authUserId: string;
  email: string;
  mfaRequired: boolean;
  mfaSatisfied: boolean;
};

export type CurrentAdminAuthState =
  | { status: "signed_out" }
  | { status: "forbidden" }
  | { status: "unavailable" }
  | {
      status: "mfa_required";
      authUserId: string;
      email: string;
      needsEnrollment: boolean;
      factorId: string | null;
    }
  | { status: "authorized"; admin: CurrentAdmin };

export async function getCurrentAdminAuthState(): Promise<CurrentAdminAuthState> {
  const supabase = await createServerSupabaseClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();

  if (userError || !userData.user) return { status: "signed_out" };
  if (userData.user.is_anonymous) return { status: "forbidden" };

  const { data: profile, error: profileError } = await supabase
    .from("admin_profiles")
    .select("email, is_active, mfa_required")
    .eq("auth_user_id", userData.user.id)
    .maybeSingle();

  if (profileError) return { status: "unavailable" };

  const { data: aal, error: aalError } =
    await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (aalError) return { status: "unavailable" };

  let verifiedTotpFactorId: string | null = null;
  if (profile?.mfa_required && aal?.currentLevel !== "aal2") {
    const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
    if (factorsError) return { status: "unavailable" };
    verifiedTotpFactorId = factors?.totp[0]?.id ?? null;
  }

  const decision = resolveAdminAccess({
    isAnonymous: Boolean(userData.user.is_anonymous),
    profile: profile
      ? {
          email: profile.email,
          isActive: profile.is_active,
          mfaRequired: profile.mfa_required,
        }
      : null,
    currentAal:
      aal?.currentLevel === "aal2" ? "aal2" : aal?.currentLevel === "aal1" ? "aal1" : null,
    verifiedTotpFactorId,
  });

  if (decision.status === "forbidden") return decision;
  if (decision.status === "mfa_required") {
    return { ...decision, authUserId: userData.user.id };
  }

  return {
    status: "authorized",
    admin: {
      authUserId: userData.user.id,
      email: decision.email,
      mfaRequired: decision.mfaRequired,
      mfaSatisfied: decision.mfaSatisfied,
    },
  };
}

export async function getCurrentAdmin(): Promise<CurrentAdmin | null> {
  const state = await getCurrentAdminAuthState();
  return state.status === "authorized" ? state.admin : null;
}
