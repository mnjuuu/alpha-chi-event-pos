import { NextResponse } from "next/server";
import { parseMfaVerifyInput } from "@/lib/auth/admin-auth-input";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const runtime = "nodejs";

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  const input = parseMfaVerifyInput(body);
  if (!input) {
    return NextResponse.json({ error: "6자리 인증 코드를 확인해 주세요." }, { status: 400 });
  }

  const state = await getCurrentAdminAuthState();
  if (state.status === "signed_out") {
    return NextResponse.json({ error: "관리자 로그인이 만료되었습니다." }, { status: 401 });
  }
  if (state.status === "unavailable") {
    return NextResponse.json({ error: "인증 상태를 확인할 수 없습니다." }, { status: 503 });
  }
  if (state.status !== "mfa_required") {
    return NextResponse.json({ error: "MFA 인증을 진행할 수 없습니다." }, { status: 403 });
  }

  const factorId = state.needsEnrollment ? input.factorId : state.factorId;
  if (!factorId) {
    return NextResponse.json({ error: "MFA 등록을 먼저 완료해 주세요." }, { status: 409 });
  }

  const supabase = await createServerSupabaseClient();
  const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
  if (factorsError) {
    return NextResponse.json({ error: "MFA 상태를 확인할 수 없습니다." }, { status: 503 });
  }

  const ownedTotpFactor = factors?.all.some(
    (factor) => factor.id === factorId && factor.factor_type === "totp",
  );
  if (!ownedTotpFactor) {
    return NextResponse.json({ error: "사용할 수 없는 MFA 등록입니다." }, { status: 403 });
  }

  const { error } = await supabase.auth.mfa.challengeAndVerify({
    factorId,
    code: input.code,
  });
  if (error) {
    return NextResponse.json({ error: "MFA 인증 코드가 올바르지 않습니다." }, { status: 401 });
  }

  const { data: aal, error: aalError } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (aalError || aal?.currentLevel !== "aal2") {
    return NextResponse.json({ error: "MFA 인증 수준을 확인할 수 없습니다." }, { status: 403 });
  }

  return NextResponse.json({ ok: true });
}
