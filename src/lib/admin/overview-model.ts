export const ADMIN_TABLE_STATUSES = [
  "EMPTY",
  "OCCUPIED",
  "CHECKOUT_PENDING",
  "RESERVED",
] as const;

export type AdminTableStatus = (typeof ADMIN_TABLE_STATUSES)[number];

export type AdminOperationalOverview = {
  generatedAt: string;
  tables: {
    total: number;
    empty: number;
    occupied: number;
    checkoutPending: number;
    reserved: number;
    unpaidGrossAmount: number;
    items: Array<{
      id: string;
      code: string;
      label: string;
      kind: "GENERAL" | "MEETING";
      status: AdminTableStatus;
      unpaidAmount: number;
      openedAt: string | null;
      nextReservationAt: string | null;
    }>;
  };
  payments: {
    completedCount: number;
    grossAmount: number;
    memberDiscountAmount: number;
    manualDiscountAmount: number;
    collectedAmount: number;
  };
  benefits: {
    memberPercentCount: number;
    memberPercentAmount: number;
    memberDrinkCount: number;
    memberDrinkAmount: number;
    manualCount: number;
    manualAmount: number;
    pendingCoinReclaimQuantity: number;
  };
  coins: {
    earned: number;
    redeemed: number;
    netAdjustments: number;
    netBalance: number;
    rewardItemQuantity: number;
  };
  meetings: {
    activeCount: number;
    depositConfirmedCount: number;
    statusCounts: Record<string, number>;
  };
  unconfirmed: {
    provisionalPaymentCount: number;
    provisionalOwnerShareAmount: number;
    coinRewardReferenceAmount: number;
    meetingIncludedReferenceAmount: number;
    confirmedMeetingDepositAmount: number;
    unconfirmedSettingCount: number;
  };
};

function asRecord(value: unknown, field: string): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error(`Invalid administrator overview field: ${field}`);
  }
  return value as Record<string, unknown>;
}

function asString(value: unknown, field: string): string {
  if (typeof value !== "string" || !value) {
    throw new Error(`Invalid administrator overview field: ${field}`);
  }
  return value;
}

function asNullableString(value: unknown, field: string): string | null {
  if (value === null) return null;
  return asString(value, field);
}

function asInteger(value: unknown, field: string): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value)) {
    throw new Error(`Invalid administrator overview field: ${field}`);
  }
  return value;
}

function asStatus(value: unknown): AdminTableStatus {
  if (!ADMIN_TABLE_STATUSES.includes(value as AdminTableStatus)) {
    throw new Error("Invalid administrator overview field: tables.items.status");
  }
  return value as AdminTableStatus;
}

function asKind(value: unknown): "GENERAL" | "MEETING" {
  if (value !== "GENERAL" && value !== "MEETING") {
    throw new Error("Invalid administrator overview field: tables.items.kind");
  }
  return value;
}

function mapNumberRecord(value: unknown, field: string): Record<string, number> {
  const record = asRecord(value, field);
  return Object.fromEntries(
    Object.entries(record).map(([key, entry]) => [key, asInteger(entry, `${field}.${key}`)]),
  );
}

export function mapAdminOperationalOverview(value: unknown): AdminOperationalOverview {
  const root = asRecord(value, "root");
  const tables = asRecord(root.tables, "tables");
  const payments = asRecord(root.payments, "payments");
  const benefits = asRecord(root.benefits, "benefits");
  const coins = asRecord(root.coins, "coins");
  const meetings = asRecord(root.meetings, "meetings");
  const unconfirmed = asRecord(root.unconfirmed, "unconfirmed");

  if (!Array.isArray(tables.items)) {
    throw new Error("Invalid administrator overview field: tables.items");
  }

  return {
    generatedAt: asString(root.generatedAt, "generatedAt"),
    tables: {
      total: asInteger(tables.total, "tables.total"),
      empty: asInteger(tables.empty, "tables.empty"),
      occupied: asInteger(tables.occupied, "tables.occupied"),
      checkoutPending: asInteger(tables.checkoutPending, "tables.checkoutPending"),
      reserved: asInteger(tables.reserved, "tables.reserved"),
      unpaidGrossAmount: asInteger(tables.unpaidGrossAmount, "tables.unpaidGrossAmount"),
      items: tables.items.map((entry) => {
        const item = asRecord(entry, "tables.items");
        return {
          id: asString(item.id, "tables.items.id"),
          code: asString(item.code, "tables.items.code"),
          label: asString(item.label, "tables.items.label"),
          kind: asKind(item.kind),
          status: asStatus(item.status),
          unpaidAmount: asInteger(item.unpaidAmount, "tables.items.unpaidAmount"),
          openedAt: asNullableString(item.openedAt, "tables.items.openedAt"),
          nextReservationAt: asNullableString(
            item.nextReservationAt,
            "tables.items.nextReservationAt",
          ),
        };
      }),
    },
    payments: {
      completedCount: asInteger(payments.completedCount, "payments.completedCount"),
      grossAmount: asInteger(payments.grossAmount, "payments.grossAmount"),
      memberDiscountAmount: asInteger(
        payments.memberDiscountAmount,
        "payments.memberDiscountAmount",
      ),
      manualDiscountAmount: asInteger(
        payments.manualDiscountAmount,
        "payments.manualDiscountAmount",
      ),
      collectedAmount: asInteger(payments.collectedAmount, "payments.collectedAmount"),
    },
    benefits: {
      memberPercentCount: asInteger(benefits.memberPercentCount, "benefits.memberPercentCount"),
      memberPercentAmount: asInteger(
        benefits.memberPercentAmount,
        "benefits.memberPercentAmount",
      ),
      memberDrinkCount: asInteger(benefits.memberDrinkCount, "benefits.memberDrinkCount"),
      memberDrinkAmount: asInteger(benefits.memberDrinkAmount, "benefits.memberDrinkAmount"),
      manualCount: asInteger(benefits.manualCount, "benefits.manualCount"),
      manualAmount: asInteger(benefits.manualAmount, "benefits.manualAmount"),
      pendingCoinReclaimQuantity: asInteger(
        benefits.pendingCoinReclaimQuantity,
        "benefits.pendingCoinReclaimQuantity",
      ),
    },
    coins: {
      earned: asInteger(coins.earned, "coins.earned"),
      redeemed: asInteger(coins.redeemed, "coins.redeemed"),
      netAdjustments: asInteger(coins.netAdjustments, "coins.netAdjustments"),
      netBalance: asInteger(coins.netBalance, "coins.netBalance"),
      rewardItemQuantity: asInteger(coins.rewardItemQuantity, "coins.rewardItemQuantity"),
    },
    meetings: {
      activeCount: asInteger(meetings.activeCount, "meetings.activeCount"),
      depositConfirmedCount: asInteger(
        meetings.depositConfirmedCount,
        "meetings.depositConfirmedCount",
      ),
      statusCounts: mapNumberRecord(meetings.statusCounts, "meetings.statusCounts"),
    },
    unconfirmed: {
      provisionalPaymentCount: asInteger(
        unconfirmed.provisionalPaymentCount,
        "unconfirmed.provisionalPaymentCount",
      ),
      provisionalOwnerShareAmount: asInteger(
        unconfirmed.provisionalOwnerShareAmount,
        "unconfirmed.provisionalOwnerShareAmount",
      ),
      coinRewardReferenceAmount: asInteger(
        unconfirmed.coinRewardReferenceAmount,
        "unconfirmed.coinRewardReferenceAmount",
      ),
      meetingIncludedReferenceAmount: asInteger(
        unconfirmed.meetingIncludedReferenceAmount,
        "unconfirmed.meetingIncludedReferenceAmount",
      ),
      confirmedMeetingDepositAmount: asInteger(
        unconfirmed.confirmedMeetingDepositAmount,
        "unconfirmed.confirmedMeetingDepositAmount",
      ),
      unconfirmedSettingCount: asInteger(
        unconfirmed.unconfirmedSettingCount,
        "unconfirmed.unconfirmedSettingCount",
      ),
    },
  };
}
