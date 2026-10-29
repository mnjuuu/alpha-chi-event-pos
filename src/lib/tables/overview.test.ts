import { describe, expect, it } from "vitest";
import { mapTableOverview } from "./model";

const row = {
  id: "10000000-0000-4000-8000-000000000001",
  code: "D01",
  label: "D01",
  zone: "D",
  kind: "GENERAL" as const,
  capacity: 4,
  is_active: true,
  x: "6.00",
  y: "8.00",
  width: "14.00",
  height: "10.00",
  active_session_id: null,
  active_session_status: null,
  opened_at: null,
  unpaid_amount: 0,
  next_reservation_id: null,
  next_reservation_at: null,
  display_status: "EMPTY",
};

describe("mapTableOverview", () => {
  it("normalizes Postgres numeric values for layout styles", () => {
    expect(mapTableOverview(row)).toMatchObject({ x: 6, y: 8, width: 14, height: 10 });
  });

  it("rejects an unknown status instead of rendering misleading state", () => {
    expect(() => mapTableOverview({ ...row, display_status: "BROKEN" })).toThrow(
      "Unknown table display status",
    );
  });
});
