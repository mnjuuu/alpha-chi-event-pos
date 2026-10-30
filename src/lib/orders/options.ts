export type ChickenFlavor = "BASIC" | "SOY" | "SPICY";
export type DessertType = "SORBET" | "BINGSU";

export type SetMenuOptions =
  | { chickenFlavor: ChickenFlavor }
  | { dessertType: DessertType; dessertMenuItemId?: string };

export type SetMenuOptionSnapshot = {
  kind?: "A_CHICKEN" | "F_DESSERT";
  chickenFlavor?: ChickenFlavor;
  chickenFlavorLabel?: string;
  dessertType?: DessertType;
  dessertTypeLabel?: string;
  dessertMenuItemId?: string;
  dessertMenuName?: string;
  dessertChoiceLabel?: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function parseSetMenuOptions(value: unknown): SetMenuOptions | undefined | null {
  if (value === undefined || value === null) return undefined;
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const option = value as Record<string, unknown>;
  if (["BASIC", "SOY", "SPICY"].includes(String(option.chickenFlavor))) {
    return { chickenFlavor: option.chickenFlavor as ChickenFlavor };
  }
  if (["SORBET", "BINGSU"].includes(String(option.dessertType))) {
    if (option.dessertMenuItemId !== undefined && (typeof option.dessertMenuItemId !== "string" || !UUID.test(option.dessertMenuItemId))) return null;
    return {
      dessertType: option.dessertType as DessertType,
      ...(typeof option.dessertMenuItemId === "string" ? { dessertMenuItemId: option.dessertMenuItemId } : {}),
    };
  }
  return Object.keys(option).length === 0 ? undefined : null;
}

export function optionSelectionComplete(sku: string, options: SetMenuOptions | undefined): boolean {
  if (sku === "SET-A") return Boolean(options && "chickenFlavor" in options);
  if (sku === "SET-F") return Boolean(options && "dessertType" in options && options.dessertMenuItemId);
  return true;
}

/** Stable identity of an option choice; equal choices give equal keys. */
export function optionsKey(options: SetMenuOptions | undefined): string {
  if (!options) return "";
  if ("chickenFlavor" in options) return `chicken:${options.chickenFlavor}`;
  return `dessert:${options.dessertType}:${options.dessertMenuItemId ?? ""}`;
}

/** Cart line identity: same menu with the same options merges, otherwise separate lines. */
export function cartLineKey(menuItemId: string, options: SetMenuOptions | undefined): string {
  return `${menuItemId}|${optionsKey(options)}`;
}

export type MissingOptionStep = "CHICKEN_FLAVOR" | "DESSERT_TYPE" | "DESSERT_ITEM";

/** Which required option is still missing, or null when nothing is. */
export function missingOptionStep(sku: string, options: SetMenuOptions | undefined): MissingOptionStep | null {
  if (sku === "SET-A") return options && "chickenFlavor" in options ? null : "CHICKEN_FLAVOR";
  if (sku === "SET-F") {
    if (!options || !("dessertType" in options)) return "DESSERT_TYPE";
    return options.dessertMenuItemId ? null : "DESSERT_ITEM";
  }
  return null;
}

export function requiresOptions(sku: string): boolean {
  return sku === "SET-A" || sku === "SET-F";
}

export const MISSING_OPTION_LABELS: Record<MissingOptionStep, string> = {
  CHICKEN_FLAVOR: "치킨 맛",
  DESSERT_TYPE: "디저트 유형",
  DESSERT_ITEM: "디저트 세부 메뉴",
};

export function optionSnapshotLabel(option: SetMenuOptionSnapshot): string | null {
  if (option.kind === "A_CHICKEN" && option.chickenFlavorLabel) return `치킨 맛: ${option.chickenFlavorLabel}`;
  if (option.kind === "F_DESSERT" && option.dessertTypeLabel && option.dessertMenuName) {
    const choice = option.dessertChoiceLabel && option.dessertChoiceLabel !== option.dessertMenuName
      ? `${option.dessertChoiceLabel} · ${option.dessertMenuName}`
      : option.dessertMenuName;
    return `${option.dessertTypeLabel}: ${choice}`;
  }
  return null;
}
