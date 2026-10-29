import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseBenefitReclaimRequest } from "@/lib/checkout/input";
import { CheckoutOperationError, confirmLiquorCoinReclaim } from "@/lib/checkout/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseBenefitReclaimRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "실물 코인을 실제로 회수했는지 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({
      reclaim: await confirmLiquorCoinReclaim(input.benefitApplicationId, input.idempotencyKey, staff.staffId),
    });
  } catch (error) {
    if (error instanceof CheckoutOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "실물 코인 회수를 확인하지 못했습니다." }, { status: 500 });
  }
}
