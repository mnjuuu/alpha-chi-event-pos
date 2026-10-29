export type AdminSettlementOverview = {
  generatedAt: string;
  confirmedGeneral: {
    paymentCount: number;
    grossAmount: number;
    memberPercentClubBurdenAmount: number;
    collectedAmount: number;
    ownerShareAmount: number;
    cashRemainderBeforeExpenses: number;
    ownerSharePolicy: "GROSS_BEFORE_DISCOUNT_50_PERCENT";
    memberPercentPolicy: "CLUB_FULL";
  };
  recordedExpenses: { amount: number; includedInFinalSettlement: false };
  unconfirmed: {
    manualDiscountPaymentCount: number;
    manualDiscountAmount: number;
    coinRewardQuantity: number;
    coinRewardReferenceAmount: number;
    meetingPaymentCount: number;
    meetingAdditionalOrderCollectedAmount: number;
    meetingConfirmedDepositCount: number;
    meetingConfirmedDepositAmount: number;
    meetingIncludedReferenceAmount: number;
  };
  finalSettlement: { available: false; reason: "UNCONFIRMED_POLICIES_REMAIN" };
};

function record(value: unknown, field: string): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error(`Invalid settlement field: ${field}`);
  }
  return value as Record<string, unknown>;
}

function integer(value: unknown, field: string) {
  if (typeof value !== "number" || !Number.isSafeInteger(value)) {
    throw new Error(`Invalid settlement field: ${field}`);
  }
  return value;
}

function literal<T extends string | boolean>(value: unknown, expected: T, field: string): T {
  if (value !== expected) throw new Error(`Invalid settlement field: ${field}`);
  return expected;
}

export function mapAdminSettlementOverview(value: unknown): AdminSettlementOverview {
  const root = record(value, "root");
  const confirmed = record(root.confirmedGeneral, "confirmedGeneral");
  const expenses = record(root.recordedExpenses, "recordedExpenses");
  const unconfirmed = record(root.unconfirmed, "unconfirmed");
  const finalSettlement = record(root.finalSettlement, "finalSettlement");
  if (typeof root.generatedAt !== "string" || !root.generatedAt) {
    throw new Error("Invalid settlement field: generatedAt");
  }

  return {
    generatedAt: root.generatedAt,
    confirmedGeneral: {
      paymentCount: integer(confirmed.paymentCount, "confirmedGeneral.paymentCount"),
      grossAmount: integer(confirmed.grossAmount, "confirmedGeneral.grossAmount"),
      memberPercentClubBurdenAmount: integer(confirmed.memberPercentClubBurdenAmount, "confirmedGeneral.memberPercentClubBurdenAmount"),
      collectedAmount: integer(confirmed.collectedAmount, "confirmedGeneral.collectedAmount"),
      ownerShareAmount: integer(confirmed.ownerShareAmount, "confirmedGeneral.ownerShareAmount"),
      cashRemainderBeforeExpenses: integer(confirmed.cashRemainderBeforeExpenses, "confirmedGeneral.cashRemainderBeforeExpenses"),
      ownerSharePolicy: literal(confirmed.ownerSharePolicy, "GROSS_BEFORE_DISCOUNT_50_PERCENT", "confirmedGeneral.ownerSharePolicy"),
      memberPercentPolicy: literal(confirmed.memberPercentPolicy, "CLUB_FULL", "confirmedGeneral.memberPercentPolicy"),
    },
    recordedExpenses: {
      amount: integer(expenses.amount, "recordedExpenses.amount"),
      includedInFinalSettlement: literal(expenses.includedInFinalSettlement, false, "recordedExpenses.includedInFinalSettlement"),
    },
    unconfirmed: {
      manualDiscountPaymentCount: integer(unconfirmed.manualDiscountPaymentCount, "unconfirmed.manualDiscountPaymentCount"),
      manualDiscountAmount: integer(unconfirmed.manualDiscountAmount, "unconfirmed.manualDiscountAmount"),
      coinRewardQuantity: integer(unconfirmed.coinRewardQuantity, "unconfirmed.coinRewardQuantity"),
      coinRewardReferenceAmount: integer(unconfirmed.coinRewardReferenceAmount, "unconfirmed.coinRewardReferenceAmount"),
      meetingPaymentCount: integer(unconfirmed.meetingPaymentCount, "unconfirmed.meetingPaymentCount"),
      meetingAdditionalOrderCollectedAmount: integer(unconfirmed.meetingAdditionalOrderCollectedAmount, "unconfirmed.meetingAdditionalOrderCollectedAmount"),
      meetingConfirmedDepositCount: integer(unconfirmed.meetingConfirmedDepositCount, "unconfirmed.meetingConfirmedDepositCount"),
      meetingConfirmedDepositAmount: integer(unconfirmed.meetingConfirmedDepositAmount, "unconfirmed.meetingConfirmedDepositAmount"),
      meetingIncludedReferenceAmount: integer(unconfirmed.meetingIncludedReferenceAmount, "unconfirmed.meetingIncludedReferenceAmount"),
    },
    finalSettlement: {
      available: literal(finalSettlement.available, false, "finalSettlement.available"),
      reason: literal(finalSettlement.reason, "UNCONFIRMED_POLICIES_REMAIN", "finalSettlement.reason"),
    },
  };
}
