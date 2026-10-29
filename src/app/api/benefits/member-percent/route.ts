import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseIdempotentSessionRequest } from "@/lib/checkout/input";
import { applyMemberPercentDiscount, CheckoutOperationError } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseIdempotentSessionRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "요청값을 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({
      benefit: await applyMemberPercentDiscount(input.tableSessionId, input.idempotencyKey, staff.staffId),
    });
  } catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "10% 회원 할인을 적용하지 못했습니다." }, { status: 500 });
  }
}
