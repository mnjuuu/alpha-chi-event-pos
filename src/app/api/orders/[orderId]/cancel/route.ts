import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";

export const runtime = "nodejs";

export async function POST(
  _request: Request,
  _context: { params: Promise<{ orderId: string }> },
) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });

  return NextResponse.json(
    { error: "이 취소 방식은 종료되었습니다. 메뉴별 취소 기능을 사용해 주세요." },
    { status: 410 },
  );
}
