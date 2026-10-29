"use client";

import Link from "next/link";
import { useState, type CSSProperties } from "react";
import {
  STATUS_META,
  formatReservationTime,
  formatWon,
  type TableOverview,
} from "@/lib/tables/model";
import styles from "./page.module.css";

const ZONES = [
  { value: "ALL", label: "전체" },
  { value: "D", label: "D구역" },
  { value: "MEETING", label: "미팅" },
  { value: "C", label: "C구역" },
  { value: "A", label: "A구역" },
  { value: "B", label: "B구역" },
] as const;

function matchesZone(table: TableOverview, zone: string) {
  if (zone === "ALL") return true;
  if (zone === "MEETING") return table.kind === "MEETING";
  return table.zone === zone;
}

function TableContents({ table }: { table: TableOverview }) {
  const status = STATUS_META[table.displayStatus];
  const reservation = formatReservationTime(table.nextReservationAt);

  return (
    <>
      <span className={styles.tableCode}>{table.label}</span>
      <span className={styles.tableStatus}>
        <span aria-hidden="true">{status.symbol}</span> {status.label}
      </span>
      <span className={styles.tableAmount}>{formatWon(table.unpaidAmount)}</span>
      {table.kind === "MEETING" && reservation && (
        <span className={styles.reservationTime}>{reservation}</span>
      )}
    </>
  );
}

export function TableMap({ tables }: { tables: TableOverview[] }) {
  const [view, setView] = useState<"map" | "list">("map");
  const [zone, setZone] = useState("ALL");
  const visibleTables = tables.filter((table) => matchesZone(table, zone));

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
                  className={`${styles.mapTable} ${styles[table.displayStatus.toLowerCase()]} ${
                    table.kind === "MEETING" ? styles.meetingTable : ""
                  } ${selected ? "" : styles.dimmed}`}
                  style={position}
                  aria-label={`${table.label}, ${STATUS_META[table.displayStatus].label}, 미결제 ${formatWon(table.unpaidAmount)}`}
                >
                  <TableContents table={table} />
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
              className={`${styles.listTable} ${styles[table.displayStatus.toLowerCase()]}`}
            >
              <TableContents table={table} />
              <span className={styles.capacity}>{table.capacity}인석</span>
            </Link>
          ))}
        </div>
      )}
    </>
  );
}
