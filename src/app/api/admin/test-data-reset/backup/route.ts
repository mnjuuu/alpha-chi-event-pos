import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { backupFileName, exportCurrentTestData } from "@/lib/admin/test-data-reset";

export async function GET() {
  if (!(await getCurrentAdmin())) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  try {
    const data = await exportCurrentTestData();
    return new Response(JSON.stringify(data, null, 2), {
      headers: {
        "content-type": "application/json; charset=utf-8",
        "content-disposition": `attachment; filename="${backupFileName("backup", new Date().toISOString())}"`,
        "cache-control": "no-store",
      },
    });
  } catch {
    return NextResponse.json({ error: "백업을 만들지 못했습니다." }, { status: 500 });
  }
}
