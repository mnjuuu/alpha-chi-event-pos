import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { createAdminExport, isExportKind } from "@/lib/admin/exports";

export async function GET(
  _request: Request,
  { params }: { params: Promise<{ kind: string }> },
) {
  if (!(await getCurrentAdmin())) {
    return NextResponse.json({ error: "관리자 권한이 필요합니다." }, { status: 403 });
  }

  const { kind } = await params;
  if (!isExportKind(kind)) {
    return NextResponse.json({ error: "지원하지 않는 내보내기입니다." }, { status: 404 });
  }

  try {
    const csv = await createAdminExport(kind);
    return new Response(csv, {
      headers: {
        "content-type": "text/csv; charset=utf-8",
        "content-disposition": `attachment; filename="alpha-chi-${kind}.csv"`,
        "cache-control": "no-store",
      },
    });
  } catch {
    return NextResponse.json({ error: "CSV를 생성하지 못했습니다." }, { status: 500 });
  }
}
