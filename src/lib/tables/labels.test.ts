import { describe, expect, it } from "vitest";
import { compareTableLabels, tableDisplayName } from "./model";

describe("table labels", () => {
  it("adds 번 to numeric labels only", () => {
    expect(tableDisplayName("7")).toBe("7번");
    expect(tableDisplayName("M01")).toBe("M01");
  });

  it("sorts numbered tables numerically before meeting tables", () => {
    const labels = ["M02", "10", "2", "M01", "19", "1"].map((label) => ({ label }));
    expect(labels.sort(compareTableLabels).map((t) => t.label)).toEqual(["1", "2", "10", "19", "M01", "M02"]);
  });
});
