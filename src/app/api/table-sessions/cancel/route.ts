import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseSessionRequest } from "@/lib/checkout/input";
import { cancelEmptySeating, CheckoutOperationError } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseSessionRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "이용 회차를 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ session: await cancelEmptySeating(input.tableSessionId, staff.staffId) }); }
  catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "착석을 취소하지 못했습니다." }, { status: 500 });
  }
}
