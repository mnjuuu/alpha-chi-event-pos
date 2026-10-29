import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseMeetingPaymentRequest } from "@/lib/checkout/input";
import { completeMeetingCheckout, MeetingOperationError } from "@/lib/meetings/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseMeetingPaymentRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "계좌이체 확인과 마감 정보를 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({ payment: await completeMeetingCheckout(input.tableSessionId, input.expectedVersion, input.transferConfirmed, input.idempotencyKey, staff.staffId) }, { status: 201 });
  } catch (error) {
    if (error instanceof MeetingOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "미팅 마감을 완료하지 못했습니다." }, { status: 500 });
  }
}
