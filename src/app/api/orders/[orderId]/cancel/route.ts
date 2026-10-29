import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { isUuid, parseCancellationReason } from "@/lib/orders/input";
import { cancelOrder, OrderOperationError } from "@/lib/orders/server";

export const runtime = "nodejs";

export async function POST(
  request: Request,
  { params }: { params: Promise<{ orderId: string }> },
) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });

  const { orderId } = await params;
  if (!isUuid(orderId)) return NextResponse.json({ error: "올바른 주문 ID가 필요합니다." }, { status: 400 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  const reason = parseCancellationReason(body);
  if (!reason) return NextResponse.json({ error: "취소 사유를 2자 이상 입력해 주세요." }, { status: 400 });

  try {
    const order = await cancelOrder(orderId, reason, staff.staffId);
    return NextResponse.json({ order });
  } catch (error) {
    if (error instanceof OrderOperationError) {
      return NextResponse.json({ error: error.message }, { status: error.status });
    }
    console.error("Failed to cancel order", error);
    return NextResponse.json({ error: "주문 취소 중 오류가 발생했습니다." }, { status: 500 });
  }
}
