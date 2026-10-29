import { NextResponse } from "next/server";
import { parseAdminLoginInput } from "@/lib/auth/admin-auth-input";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const runtime = "nodejs";

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  const input = parseAdminLoginInput(body);
  if (!input) {
    return NextResponse.json({ error: "이메일과 비밀번호를 입력해 주세요." }, { status: 400 });
  }

  const supabase = await createServerSupabaseClient();
  const { data: signIn, error: signInError } = await supabase.auth.signInWithPassword({
    email: input.email,
    password: input.password,
  });

  if (signInError || !signIn.user) {
    return NextResponse.json({ error: "관리자 인증에 실패했습니다." }, { status: 401 });
  }

  const { data: profile, error: profileError } = await supabase
    .from("admin_profiles")
    .select("email, is_active, mfa_required")
    .eq("auth_user_id", signIn.user.id)
    .maybeSingle();

  if (profileError) {
    await supabase.auth.signOut({ scope: "local" });
    return NextResponse.json(
      { error: "관리자 인증 상태를 확인할 수 없습니다." },
      { status: 503 },
    );
  }

  if (!profile?.is_active || signIn.user.is_anonymous) {
    await supabase.auth.signOut({ scope: "local" });
    return NextResponse.json({ error: "관리자 권한이 없습니다." }, { status: 403 });
  }

  const { data: aal, error: aalError } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  if (aalError) {
    await supabase.auth.signOut({ scope: "local" });
    return NextResponse.json(
      { error: "관리자 인증 상태를 확인할 수 없습니다." },
      { status: 503 },
    );
  }

  if (profile.mfa_required && aal?.currentLevel !== "aal2") {
    const { data: factors, error: factorsError } = await supabase.auth.mfa.listFactors();
    if (factorsError) {
      return NextResponse.json(
        { error: "MFA 상태를 확인할 수 없습니다." },
        { status: 503 },
      );
    }

    return NextResponse.json(
      {
        nextStep: factors?.totp.length ? "mfa_verify" : "mfa_enroll",
        message: "MFA 인증을 완료해 주세요.",
      },
      { status: 202 },
    );
  }

  return NextResponse.json({
    admin: { id: signIn.user.id, email: profile.email },
    nextStep: "complete",
  });
}
