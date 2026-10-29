import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseCancelOrderItemsInput } from "@/lib/orders/input";
import { cancelOrderItems, OrderOperationError } from "@/lib/orders/server";

export const runtime = "nodejs";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });

  const input = parseCancelOrderItemsInput(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "취소할 메뉴·수량·사유를 확인해 주세요." }, { status: 400 });

  try {
    return NextResponse.json({ cancellation: await cancelOrderItems(input, staff.staffId) });
  } catch (error) {
    if (error instanceof OrderOperationError) {
      return NextResponse.json({ error: error.message }, { status: error.status });
    }
    console.error("Failed to cancel order items", error);
    return NextResponse.json({ error: "메뉴 취소 중 오류가 발생했습니다." }, { status: 500 });
  }
}
