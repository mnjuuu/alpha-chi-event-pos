import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { RESET_CONFIRM_TEXT, TestDataResetError, resetTestData } from "@/lib/admin/test-data-reset";

export async function POST(request: Request) {
  if (!(await getCurrentAdmin())) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  const body = (await request.json().catch(() => null)) as { confirmText?: unknown } | null;
  if (body?.confirmText !== RESET_CONFIRM_TEXT) {
    return NextResponse.json({ error: `확인 문구 "${RESET_CONFIRM_TEXT}"를 정확히 입력해 주세요.` }, { status: 400 });
  }
  try {
    return NextResponse.json(await resetTestData(RESET_CONFIRM_TEXT));
  } catch (error) {
    const status = error instanceof TestDataResetError ? error.status : 500;
    const message = error instanceof TestDataResetError ? error.message : "초기화하지 못했습니다. 데이터는 변경되지 않았습니다.";
    return NextResponse.json({ error: message }, { status });
  }
}
