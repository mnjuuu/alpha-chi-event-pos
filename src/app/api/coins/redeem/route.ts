import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseCoinRedemptionRequest } from "@/lib/checkout/input";
import { CheckoutOperationError, redeemCoins } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseCoinRedemptionRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "교환 메뉴와 수량을 확인해 주세요." }, { status: 400 });
  try { return NextResponse.json({ redemption: await redeemCoins(input.tableSessionId, input.menuItemId, input.quantity, input.options, input.idempotencyKey, staff.staffId) }, { status: 201 }); }
  catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "코인 메뉴를 교환하지 못했습니다." }, { status: 500 });
  }
}
