import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parsePlaceOrderInput } from "@/lib/orders/input";
import { OrderOperationError, placeOrder } from "@/lib/orders/server";

export const runtime = "nodejs";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  const input = parsePlaceOrderInput(body);
  if (!input) return NextResponse.json({ error: "주문 내용을 확인해 주세요." }, { status: 400 });

  try {
    const order = await placeOrder(input, staff.staffId);
    return NextResponse.json({ order }, { status: order.wasCreated ? 201 : 200 });
  } catch (error) {
    if (error instanceof OrderOperationError) {
      return NextResponse.json({ error: error.message }, { status: error.status });
    }
    console.error("Failed to place order", error);
    return NextResponse.json({ error: "주문 저장 중 오류가 발생했습니다." }, { status: 500 });
  }
}
