import { describe, expect, it, vi } from "vitest";
import {
  StartTableSessionError,
  startGeneralTableSession,
  type StartTableSessionRepository,
} from "./start-session";

function repository(overrides: Partial<StartTableSessionRepository> = {}): StartTableSessionRepository {
  return {
    findTable: vi.fn().mockResolvedValue({ id: "table-1", isActive: true, kind: "GENERAL" }),
    findActiveSession: vi.fn().mockResolvedValue(null),
    createSession: vi.fn().mockResolvedValue({
      session: { id: "session-1", status: "OPEN" },
      conflict: false,
    }),
    ...overrides,
  };
}

describe("startGeneralTableSession", () => {
  it("creates a session with the server-verified staff id", async () => {
    const repo = repository();
    await expect(startGeneralTableSession(repo, "table-1", "staff-1")).resolves.toEqual({
      id: "session-1",
      status: "OPEN",
      wasCreated: true,
    });
    expect(repo.createSession).toHaveBeenCalledWith("table-1", "staff-1");
  });

  it("returns the existing session for a repeated request", async () => {
    const repo = repository({
      findActiveSession: vi.fn().mockResolvedValue({ id: "session-existing", status: "OPEN" }),
    });
    await expect(startGeneralTableSession(repo, "table-1", "staff-1")).resolves.toMatchObject({
      id: "session-existing",
      wasCreated: false,
    });
    expect(repo.createSession).not.toHaveBeenCalled();
  });

  it("recovers from a concurrent unique-index conflict", async () => {
    const findActiveSession = vi
      .fn()
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce({ id: "session-concurrent", status: "OPEN" });
    const repo = repository({
      findActiveSession,
      createSession: vi.fn().mockResolvedValue({ session: null, conflict: true }),
    });
    await expect(startGeneralTableSession(repo, "table-1", "staff-1")).resolves.toMatchObject({
      id: "session-concurrent",
      wasCreated: false,
    });
  });

  it("blocks meeting tables until the meeting workflow is implemented", async () => {
    const repo = repository({
      findTable: vi.fn().mockResolvedValue({ id: "meeting-1", isActive: true, kind: "MEETING" }),
    });
    await expect(startGeneralTableSession(repo, "meeting-1", "staff-1")).rejects.toEqual(
      expect.objectContaining<Partial<StartTableSessionError>>({ code: "MEETING_NOT_SUPPORTED" }),
    );
  });
});
