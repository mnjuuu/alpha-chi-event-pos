export type ActiveTableSession = {
  id: string;
  status: "OPEN" | "CHECKOUT_PENDING";
};

export type StartTableSessionRepository = {
  findTable(tableId: string): Promise<{ id: string; isActive: boolean; kind: "GENERAL" | "MEETING" } | null>;
  findActiveSession(tableId: string): Promise<ActiveTableSession | null>;
  createSession(tableId: string, staffId: string): Promise<
    | { session: ActiveTableSession; conflict: false }
    | { session: null; conflict: true }
  >;
};

export class StartTableSessionError extends Error {
  constructor(
    public readonly code: "TABLE_NOT_FOUND" | "TABLE_INACTIVE" | "MEETING_NOT_SUPPORTED" | "CREATE_FAILED",
    message: string,
  ) {
    super(message);
  }
}

export async function startGeneralTableSession(
  repository: StartTableSessionRepository,
  tableId: string,
  staffId: string,
): Promise<ActiveTableSession & { wasCreated: boolean }> {
  const table = await repository.findTable(tableId);
  if (!table) throw new StartTableSessionError("TABLE_NOT_FOUND", "테이블을 찾을 수 없습니다.");
  if (!table.isActive) throw new StartTableSessionError("TABLE_INACTIVE", "현재 비활성화된 테이블입니다.");
  if (table.kind === "MEETING") {
    throw new StartTableSessionError("MEETING_NOT_SUPPORTED", "미팅 입장 처리는 6단계에서 제공됩니다.");
  }

  const existing = await repository.findActiveSession(tableId);
  if (existing) return { ...existing, wasCreated: false };

  const result = await repository.createSession(tableId, staffId);
  if (result.session) return { ...result.session, wasCreated: true };

  if (result.conflict) {
    const concurrentSession = await repository.findActiveSession(tableId);
    if (concurrentSession) return { ...concurrentSession, wasCreated: false };
  }

  throw new StartTableSessionError("CREATE_FAILED", "이용 회차를 시작하지 못했습니다.");
}
