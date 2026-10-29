import { NextResponse } from "next/server";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { startTableSession } from "@/lib/tables/start-session.server";
import { StartTableSessionError } from "@/lib/tables/start-session";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export async function POST(request: Request) {
  const staff = await getCurrentStaff();
  if (!staff) return NextResponse.json({ error: "직원 인증이 필요합니다." }, { status: 401 });

  let body: { tableId?: unknown };
  try {
    body = (await request.json()) as { tableId?: unknown };
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  if (typeof body.tableId !== "string" || !UUID_PATTERN.test(body.tableId)) {
    return NextResponse.json({ error: "올바른 테이블 ID가 필요합니다." }, { status: 400 });
  }

  try {
    const session = await startTableSession(body.tableId, staff.staffId);
    return NextResponse.json({ session }, { status: session.wasCreated ? 201 : 200 });
  } catch (error) {
    if (error instanceof StartTableSessionError) {
      const status = error.code === "TABLE_NOT_FOUND" ? 404 : error.code === "CREATE_FAILED" ? 409 : 422;
      return NextResponse.json({ error: error.message }, { status });
    }

    console.error("Failed to start table session", error);
    return NextResponse.json({ error: "이용 회차 시작 중 오류가 발생했습니다." }, { status: 500 });
  }
}
