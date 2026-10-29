import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { parseExpenseCorrection, parseExpenseCreate } from "@/lib/admin/expense-input";
import { correctExpense, recordExpense } from "@/lib/admin/expenses";

function status(error: unknown) {
  const code = (error as { code?: string })?.code;
  return code === "42501" ? 403 : code === "P0002" ? 404 : code === "23505" || code === "55000" ? 409 : code === "22023" ? 400 : 500;
}
export async function POST(request: Request) {
  if (!await getCurrentAdmin()) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  const input = parseExpenseCreate(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "비용 입력값을 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ expense: await recordExpense(input) }); }
  catch (error) { return NextResponse.json({ error: "비용을 기록하지 못했습니다." }, { status: status(error) }); }
}
export async function PATCH(request: Request) {
  if (!await getCurrentAdmin()) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  const input = parseExpenseCorrection(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "정정 입력값을 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ expense: await correctExpense(input) }); }
  catch (error) { return NextResponse.json({ error: "비용을 정정하지 못했습니다." }, { status: status(error) }); }
}
