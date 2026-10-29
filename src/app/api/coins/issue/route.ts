import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseCoinIssueRequest } from "@/lib/checkout/input";
import { CheckoutOperationError, issueCoins } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseCoinIssueRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "코인 지급 수량을 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ transaction: await issueCoins(input.orderItemId, input.quantity, input.idempotencyKey, staff.staffId) }); }
  catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "코인을 지급하지 못했습니다." }, { status: 500 });
  }
}
