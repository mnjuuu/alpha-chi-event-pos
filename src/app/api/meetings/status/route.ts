import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseMeetingStatusRequest } from "@/lib/meetings/input";
import { advanceMeeting, MeetingOperationError } from "@/lib/meetings/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseMeetingStatusRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "준비 상태 정보를 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({ reservation: await advanceMeeting(input.meetingReservationId, input.targetStatus, input.idempotencyKey, staff.staffId) });
  } catch (error) {
    if (error instanceof MeetingOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "준비 상태를 저장하지 못했습니다." }, { status: 500 });
  }
}
