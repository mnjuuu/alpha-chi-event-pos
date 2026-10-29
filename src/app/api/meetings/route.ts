import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { parseCreateMeetingRequest } from "@/lib/meetings/input";
import { createMeeting, MeetingOperationError } from "@/lib/meetings/server";

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });
  const input = parseCreateMeetingRequest(await request.json().catch(() => null));
  if (!input) return NextResponse.json({ error: "예약 정보를 확인해 주세요." }, { status: 400 });
  try {
    return NextResponse.json({ reservation: await createMeeting(input, staff.staffId) }, { status: 201 });
  } catch (error) {
    if (error instanceof MeetingOperationError) return NextResponse.json({ error: error.message }, { status: error.status });
    return NextResponse.json({ error: "미팅 예약을 저장하지 못했습니다." }, { status: 500 });
  }
}
