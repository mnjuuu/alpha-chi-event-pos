import { NextResponse } from "next/server";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";

export async function GET() {
  const state = await getCurrentAdminAuthState();
  if (state.status === "signed_out") {
    return NextResponse.json({ error: "관리자 로그인이 필요합니다." }, { status: 401 });
  }
  if (state.status === "unavailable") {
    return NextResponse.json({ error: "인증 상태를 확인할 수 없습니다." }, { status: 503 });
  }
  if (state.status !== "authorized") {
    return NextResponse.json(
      {
        error:
          state.status === "mfa_required"
            ? "MFA 인증을 완료해 주세요."
            : "관리자 권한이 필요합니다.",
      },
      { status: 403 },
    );
  }

  return NextResponse.json({ ok: true, admin: state.admin });
}
