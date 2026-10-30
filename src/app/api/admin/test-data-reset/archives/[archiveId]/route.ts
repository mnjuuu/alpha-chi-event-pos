import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { TestDataResetError, backupFileName, getTestDataArchive } from "@/lib/admin/test-data-reset";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export async function GET(_request: Request, { params }: { params: Promise<{ archiveId: string }> }) {
  if (!(await getCurrentAdmin())) return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  const { archiveId } = await params;
  if (!UUID.test(archiveId)) return NextResponse.json({ error: "백업을 찾을 수 없습니다." }, { status: 404 });
  try {
    const archive = (await getTestDataArchive(archiveId)) as { exportedAt: string };
    return new Response(JSON.stringify(archive, null, 2), {
      headers: {
        "content-type": "application/json; charset=utf-8",
        "content-disposition": `attachment; filename="${backupFileName("reset", archive.exportedAt)}"`,
        "cache-control": "no-store",
      },
    });
  } catch (error) {
    const status = error instanceof TestDataResetError ? error.status : 500;
    return NextResponse.json({ error: "백업을 내려받지 못했습니다." }, { status });
  }
}
