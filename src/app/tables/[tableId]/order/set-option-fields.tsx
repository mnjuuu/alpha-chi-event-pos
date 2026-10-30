"use client";

import { MISSING_OPTION_LABELS, type DessertType, type MissingOptionStep, type SetMenuOptions } from "@/lib/orders/options";
import type { MenuItem } from "@/lib/orders/model";
import styles from "./order.module.css";

function MissingNotice({ step }: { step: MissingOptionStep }) {
  return <p className={styles.optionMissingNotice} role="alert">옵션을 선택해주세요: {MISSING_OPTION_LABELS[step]}</p>;
}

export function SetOptionFields({ menu, menuItems, value, disabled, onChange, missingStep = null }: {
  menu: MenuItem;
  menuItems: MenuItem[];
  value?: SetMenuOptions;
  disabled: boolean;
  onChange: (value: SetMenuOptions) => void;
  /** Highlighted when staff tried to add the menu without this choice. */
  missingStep?: MissingOptionStep | null;
}) {
  if (menu.sku === "SET-A") {
    const selected = value && "chickenFlavor" in value ? value.chickenFlavor : undefined;
    return <fieldset className={`${styles.optionFieldset} ${missingStep ? styles.optionMissing : ""}`} disabled={disabled}>
      <legend>치킨 맛 필수 선택</legend>
      {missingStep ? <MissingNotice step={missingStep} /> : null}
      <div className={`${styles.optionButtons} ${missingStep === "CHICKEN_FLAVOR" ? styles.optionStepMissing : ""}`}>
        {(["BASIC", "SOY", "SPICY"] as const).map((flavor, index) => <button
          key={flavor} type="button" aria-pressed={selected === flavor}
          onClick={() => onChange({ chickenFlavor: flavor })}
        >{["기본", "간장", "양념"][index]}</button>)}
      </div>
    </fieldset>;
  }

  if (menu.sku !== "SET-F") return null;
  const selected = value && "dessertType" in value ? value : undefined;
  const choices = menuItems.filter((candidate) => selected?.dessertType === "SORBET"
    ? ["FOOD-019", "FOOD-020"].includes(candidate.sku)
    : selected?.dessertType === "BINGSU" ? ["FOOD-021", "FOOD-022"].includes(candidate.sku) : false);
  const selectType = (dessertType: DessertType) => onChange({ dessertType });

  return <fieldset className={`${styles.optionFieldset} ${missingStep ? styles.optionMissing : ""}`} disabled={disabled}>
    <legend>디저트 필수 선택</legend>
    {missingStep ? <MissingNotice step={missingStep} /> : null}
    <span className={styles.optionStep}>1. 유형</span>
    <div className={`${styles.optionButtons} ${missingStep === "DESSERT_TYPE" ? styles.optionStepMissing : ""}`}>
      <button type="button" aria-pressed={selected?.dessertType === "SORBET"} onClick={() => selectType("SORBET")}>샤베트류</button>
      <button type="button" aria-pressed={selected?.dessertType === "BINGSU"} onClick={() => selectType("BINGSU")}>빙수류</button>
    </div>
    <span className={styles.optionStep}>2. 세부 메뉴</span>
    {selected ? <div className={`${styles.optionButtons} ${missingStep === "DESSERT_ITEM" ? styles.optionStepMissing : ""}`}>
      {choices.map((choice, index) => <button
        key={choice.id} type="button" aria-pressed={selected.dessertMenuItemId === choice.id}
        onClick={() => onChange({ dessertType: selected.dessertType, dessertMenuItemId: choice.id })}
      >{selected.dessertType === "SORBET" ? `${index === 0 ? "A" : "B"}샤베트 · ${choice.name}` : choice.name}</button>)}
    </div> : <p className={styles.optionHint}>유형을 먼저 선택하세요.</p>}
  </fieldset>;
}
