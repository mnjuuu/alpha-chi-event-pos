import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseMeetingDepositRequest } from "@/lib/meetings/input";
import { MeetingOperationError, updateMeetingDeposit } from "@/lib/meetings/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseMeetingDepositRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "선입금 정보를 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({ reservation: await updateMeetingDeposit(input.meetingReservationId, input.depositAmount, input.depositConfirmed, input.idempotencyKey, staff.staffId) });
  } catch (error) {
    if (error instanceof MeetingOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "선입금 정보를 저장하지 못했습니다." }, { status: 500 });
  }
}
