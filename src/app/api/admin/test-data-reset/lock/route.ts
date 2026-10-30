import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { LOCK_CONFIRM_TEXT, TestDataResetError, lockTestDataReset } from "@/lib/admin/test-data-reset";

export async function POST(request: Request) {
  if (!(await getCurrentAdmin())) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  const body = (await request.json().catch(() => null)) as { confirmText?: unknown } | null;
  if (body?.confirmText !== LOCK_CONFIRM_TEXT) {
    return NextResponse.json({ error: `확인 문구 "${LOCK_CONFIRM_TEXT}"을 정확히 입력해 주세요.` }, { status: 400 });
  }
  try {
    await lockTestDataReset(LOCK_CONFIRM_TEXT);
    return NextResponse.json({ locked: true });
  } catch (error) {
    const status = error instanceof TestDataResetError ? error.status : 500;
    return NextResponse.json({ error: error instanceof TestDataResetError ? error.message : "잠그지 못했습니다." }, { status });
  }
}
