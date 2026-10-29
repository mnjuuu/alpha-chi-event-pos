import { NextResponse } from "next/server";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const runtime = "nodejs";

export async function POST() {
  const state = await getCurrentAdminAuthState();
  if (state.status === "signed_out") {
    return NextResponse.json({ error: "관리자 로그인이 만료되었습니다." }, { status: 401 });
  }
  if (state.status === "unavailable") {
    return NextResponse.json({ error: "인증 상태를 확인할 수 없습니다." }, { status: 503 });
  }
  if (state.status !== "mfa_required") {
    return NextResponse.json({ error: "MFA 등록을 진행할 수 없습니다." }, { status: 403 });
  }
  if (!state.needsEnrollment) {
    return NextResponse.json({ error: "등록된 MFA로 인증해 주세요." }, { status: 409 });
  }

  const supabase = await createServerSupabaseClient();
  const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
  if (factorsError) {
    return NextResponse.json({ error: "MFA 상태를 확인할 수 없습니다." }, { status: 503 });
  }

  for (const factor of factors?.all ?? []) {
    if (factor.factor_type === "totp" && factor.status === "unverified") {
      const { error } = await supabase.auth.mfa.unenroll({ factorId: factor.id });
      if (error) {
        return NextResponse.json(
          { error: "이전 MFA 등록 요청을 정리할 수 없습니다." },
          { status: 409 },
        );
      }
    }
  }

  const { data, error } = await supabase.auth.mfa.enroll({
    factorType: "totp",
    friendlyName: "ALPHA-CHI EVENT POS",
  });
  if (error || !data.totp) {
    return NextResponse.json({ error: "MFA 등록을 시작하지 못했습니다." }, { status: 400 });
  }

  return NextResponse.json({
    factorId: data.id,
    qrCode: data.totp.qr_code,
    secret: data.totp.secret,
  });
}
