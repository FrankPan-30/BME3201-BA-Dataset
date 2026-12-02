export type CalendarCell = {
  dateKey: string;
  day: number;
  inCurrentMonth: boolean;
};

export function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

export function formatYearMonthKey(year: number, monthIndex: number): string {
  return `${year}-${pad2(monthIndex + 1)}`;
}

export function parseDateKey(dateKey: string): { year: number; monthIndex: number; day: number } | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateKey);
  if (!m) return null;
  const year = Number(m[1]);
  const monthIndex = Number(m[2]) - 1;
  const day = Number(m[3]);
  if (monthIndex < 0 || monthIndex > 11 || day < 1 || day > 31) return null;
  return { year, monthIndex, day };
}

export function shiftMonth(year: number, monthIndex: number, delta: number): { year: number; monthIndex: number } {
  const total = year * 12 + monthIndex + delta;
  const nextYear = Math.floor(total / 12);
  const nextMonth = ((total % 12) + 12) % 12;
  return { year: nextYear, monthIndex: nextMonth };
}

/**
 * Builds a Monday-first 6x7 (42-cell) calendar grid for the given year & 0-based monthIndex.
 */
export function buildCalendarMonthGrid(year: number, monthIndex: number): CalendarCell[] {
  const firstDay = new Date(year, monthIndex, 1);
  // Monday = 0 .. Sunday = 6
  const lead = (firstDay.getDay() + 6) % 7;
  const cells: CalendarCell[] = [];
  for (let i = 0; i < 42; i++) {
    const d = new Date(year, monthIndex, 1 - lead + i);
    const y = d.getFullYear();
    const m = d.getMonth();
    const day = d.getDate();
    cells.push({
      dateKey: `${y}-${pad2(m + 1)}-${pad2(day)}`,
      day,
      inCurrentMonth: y === year && m === monthIndex,
    });
  }
  return cells;
}

/**
 * Steps chronologically across sorted recorded dateKeys (ascending).
 */
export function stepRecordedDate(
  sortedDatesAsc: readonly string[],
  current: string | null,
  dir: -1 | 1,
): string | null {
  if (sortedDatesAsc.length === 0) return null;
  if (!current) return dir === -1 ? sortedDatesAsc[0] : sortedDatesAsc[sortedDatesAsc.length - 1];
  const idx = sortedDatesAsc.indexOf(current);
  if (idx === -1) {
    return dir === -1 ? sortedDatesAsc[0] : sortedDatesAsc[sortedDatesAsc.length - 1];
  }
  const nextIdx = idx + dir;
  if (nextIdx < 0 || nextIdx >= sortedDatesAsc.length) return current;
  return sortedDatesAsc[nextIdx];
}
