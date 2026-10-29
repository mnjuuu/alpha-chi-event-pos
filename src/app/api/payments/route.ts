import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parsePaymentRequest } from "@/lib/checkout/input";
import { CheckoutOperationError, completeCheckout } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parsePaymentRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "계좌이체 확인과 결제 정보를 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ payment: await completeCheckout(input.tableSessionId, input.expectedVersion, input.idempotencyKey, staff.staffId) }, { status: 201 }); }
  catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "결제를 완료하지 못했습니다." }, { status: 500 });
  }
}
