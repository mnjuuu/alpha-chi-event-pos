"use client";

import Link from "next/link";
import { useEffect, useState, type CSSProperties } from "react";
import {
  STATUS_META,
  formatCompactWon,
  formatElapsedTime,
  formatReservationTime,
  formatWon,
  isRoundTable,
  tableDisplayName,
  type TableOverview,
} from "@/lib/tables/model";
import styles from "./page.module.css";

const ZONES = [
  { value: "ALL", label: "전체" },
  { value: "D", label: "1–4번" },
  { value: "C", label: "5–13번" },
  { value: "A", label: "14–19번" },
  { value: "B", label: "20–21번" },
  { value: "MEETING", label: "미팅" },
] as const;

function matchesZone(table: TableOverview, zone: string) {
  if (zone === "ALL") return true;
  if (zone === "MEETING") return table.kind === "MEETING";
  return table.zone === zone;
}

function TableContents({ table, nowMs, compact = false }: { table: TableOverview; nowMs: number; compact?: boolean }) {
  const status = STATUS_META[table.displayStatus];
  const reservation = formatReservationTime(table.nextReservationAt);
  const inUse = table.activeSessionId !== null;
  const elapsed = inUse ? formatElapsedTime(table.openedAt, nowMs) : "-";
  const amount = inUse ? (compact ? formatCompactWon(table.unpaidAmount) : formatWon(table.unpaidAmount)) : "-";
  const coins = inUse ? (compact ? `${table.coinBalance}C` : `코인 ${table.coinBalance}`) : "-";

  return (
    <>
      <span className={styles.tableHeading}>
        <span className={styles.tableCode}>{table.label}</span>
        {table.sessionRound !== null ? <span className={styles.sessionRound}>{table.sessionRound}회차</span> : null}
      </span>
      <span className={styles.tableRuntime}>
        <span className={styles.tableStatus}>
          <span aria-hidden="true">{status.symbol}</span> {status.label}
        </span>
        <span className={styles.tableElapsed}>{elapsed}</span>
      </span>
      <span className={styles.tableMetrics}>
        <span className={styles.tableAmount}>{amount}</span>
        <span className={styles.tableCoins}>{coins}</span>
      </span>
      {table.kind === "MEETING" && reservation && (
        <span className={styles.reservationTime}>{reservation}</span>
      )}
    </>
  );
}

function fulfillmentClass(table: TableOverview) {
  if (table.fulfillmentStatus === "PENDING") return styles.servicePending;
  if (table.fulfillmentStatus === "COMPLETE") return styles.serviceComplete;
  return styles.serviceEmpty;
}

export function TableMap({ tables, renderedAt }: { tables: TableOverview[]; renderedAt: string }) {
  const [view, setView] = useState<"map" | "list">("map");
  const [zone, setZone] = useState("ALL");
  const [nowMs, setNowMs] = useState(() => new Date(renderedAt).getTime());
  const visibleTables = tables.filter((table) => matchesZone(table, zone));

  useEffect(() => {
    const timer = window.setInterval(() => setNowMs(Date.now()), 60_000);
    return () => window.clearInterval(timer);
  }, []);

  return (
    <>
      <div className={styles.controls}>
        <div className={styles.segmented} aria-label="보기 방식">
          <button type="button" aria-pressed={view === "map"} onClick={() => setView("map")}>
            배치도
          </button>
          <button type="button" aria-pressed={view === "list"} onClick={() => setView("list")}>
            목록
          </button>
        </div>
        <div className={styles.zoneFilters} aria-label="구역 필터">
          {ZONES.map((item) => (
            <button
              key={item.value}
              type="button"
              aria-pressed={zone === item.value}
              onClick={() => setZone(item.value)}
            >
              {item.label}
            </button>
          ))}
        </div>
      </div>
      <div className={styles.serviceLegend} aria-label="메뉴 제공 상태 범례">
        <span><i className={styles.legendEmpty} />빈 테이블</span>
        <span><i className={styles.legendComplete} />제공 완료</span>
        <span><i className={styles.legendPending} />제공 대기</span>
      </div>

      {view === "map" ? (
        <div className={styles.mapScroller}>
          <div className={styles.mapCanvas} aria-label="당나발포차 테이블 배치도">
            <div className={`${styles.facility} ${styles.cocktail}`}>칵테일 제조대</div>
            <div className={`${styles.facility} ${styles.kitchen}`}>주방</div>
            <div className={`${styles.facility} ${styles.restroom}`}>화장실</div>
            <div className={`${styles.facility} ${styles.entrance}`}>출입문</div>
            <div className={`${styles.zoneLabel} ${styles.meetingLabel}`}>미팅 공간</div>
            {tables.map((table) => {
              const selected = matchesZone(table, zone);
              const position: CSSProperties = {
                left: `${table.x}%`,
                top: `${table.y}%`,
                width: `${table.width}%`,
                height: `${table.height}%`,
              };
              return (
                <Link
                  key={table.id}
                  href={`/tables/${table.code}`}
                  className={`${styles.mapTable} ${fulfillmentClass(table)} ${
                    table.kind === "MEETING" ? styles.meetingTable : ""
                  } ${isRoundTable(table) ? styles.roundTable : ""} ${selected ? "" : styles.dimmed}`}
                  style={position}
                  aria-label={`${tableDisplayName(table.label)} 테이블, ${table.sessionRound !== null ? `${table.sessionRound}회차, ` : ""}${STATUS_META[table.displayStatus].label}, 경과 ${table.activeSessionId ? formatElapsedTime(table.openedAt, nowMs) : "없음"}, 미결제 ${table.activeSessionId ? formatWon(table.unpaidAmount) : "없음"}, 코인 ${table.activeSessionId ? `${table.coinBalance}개` : "없음"}`}
                >
                  <TableContents table={table} nowMs={nowMs} compact />
                </Link>
              );
            })}
          </div>
        </div>
      ) : (
        <div className={styles.tableList}>
          {visibleTables.map((table) => (
            <Link
              key={table.id}
              href={`/tables/${table.code}`}
              className={`${styles.listTable} ${fulfillmentClass(table)}`}
            >
              <TableContents table={table} nowMs={nowMs} />
              <span className={styles.capacity}>{table.capacity}인석</span>
            </Link>
          ))}
        </div>
      )}
    </>
  );
}
