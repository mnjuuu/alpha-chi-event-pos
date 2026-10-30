import { describe, expect, it } from "vitest";
import { missingOptionStep, requiresOptions } from "./options";

describe("missingOptionStep", () => {
  it("asks for the A set chicken flavor", () => {
    expect(missingOptionStep("SET-A", undefined)).toBe("CHICKEN_FLAVOR");
    expect(missingOptionStep("SET-A", { chickenFlavor: "SOY" })).toBeNull();
  });

  it("asks for the F set dessert type, then the dessert item", () => {
    expect(missingOptionStep("SET-F", undefined)).toBe("DESSERT_TYPE");
    expect(missingOptionStep("SET-F", { dessertType: "SORBET" })).toBe("DESSERT_ITEM");
    expect(missingOptionStep("SET-F", { dessertType: "SORBET", dessertMenuItemId: "20000000-0000-4000-8000-000000000019" })).toBeNull();
  });

  it("never blocks menus without required options", () => {
    expect(missingOptionStep("FOOD-003", undefined)).toBeNull();
    expect(requiresOptions("FOOD-003")).toBe(false);
    expect(requiresOptions("SET-F")).toBe(true);
  });
});
