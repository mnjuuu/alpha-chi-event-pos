import { describe, expect, it } from "vitest";
import { compareTableLabels, isRoundTable, tableDisplayName } from "./model";

describe("table labels", () => {
  it("adds 번 to numeric labels only", () => {
    expect(tableDisplayName("7")).toBe("7번");
    expect(tableDisplayName("M01")).toBe("M01");
  });

  it("sorts numbered tables numerically before meeting tables", () => {
    const labels = ["M02", "10", "2", "M01", "19", "1"].map((label) => ({ label }));
    expect(labels.sort(compareTableLabels).map((t) => t.label)).toEqual(["1", "2", "10", "19", "M01", "M02"]);
  });

  it("marks tables 14–21 as round", () => {
    expect(isRoundTable({ kind: "GENERAL", label: "14" })).toBe(true);
    expect(isRoundTable({ kind: "GENERAL", label: "21" })).toBe(true);
    expect(isRoundTable({ kind: "GENERAL", label: "13" })).toBe(false);
    expect(isRoundTable({ kind: "MEETING", label: "M01" })).toBe(false);
  });
});
