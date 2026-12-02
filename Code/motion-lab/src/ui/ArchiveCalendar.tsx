import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Calendar, ChevronDown, ChevronLeft, ChevronRight, X } from 'lucide-react';
import type { Lang } from '../text';
import { formatLocalDateKey, type ArchiveText } from './archive';
import {
  buildCalendarMonthGrid, formatYearMonthKey, parseDateKey, shiftMonth, stepRecordedDate,
} from './calendarUtils';

export type CalendarDayInfo = {
  dateKey: string;
  totalCount: number;
  pareticCount: number;
  healthyCount: number;
  avgScore: number | null;
};

const weekdaysZh = ['一', '二', '三', '四', '五', '六', '日'] as const;
const weekdaysEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] as const;
const monthNamesEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'] as const;

export function ArchiveCalendar({
  dateMap,
  totalCount,
  selectedDate,
  onSelectDate,
  open,
  onOpenChange,
  lang,
  copy,
}: {
  dateMap: ReadonlyMap<string, CalendarDayInfo>;
  totalCount: number;
  selectedDate: string | null;
  onSelectDate: (dateKey: string | null) => void;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  lang: Lang;
  copy: ArchiveText;
}) {
  const triggerRef = useRef<HTMLButtonElement>(null);
  const popoverRef = useRef<HTMLDivElement>(null);
  const [popPos, setPopPos] = useState<{ top: number; left: number }>({ top: 0, left: 0 });

  const sortedDatesAsc = useMemo(() => [...dateMap.keys()].sort((a, b) => a.localeCompare(b)), [dateMap]);
  const latestDateKey = sortedDatesAsc.length > 0 ? sortedDatesAsc[sortedDatesAsc.length - 1] : null;
  const recentDatesDesc = useMemo(() => [...sortedDatesAsc].reverse().slice(0, 3), [sortedDatesAsc]);
  const todayKey = formatLocalDateKey(Date.now());

  const initialAnchor = parseDateKey(selectedDate ?? latestDateKey ?? todayKey) ?? {
    year: new Date().getFullYear(),
    monthIndex: new Date().getMonth(),
    day: 1,
  };
  const [viewMonth, setViewMonth] = useState<{ year: number; monthIndex: number }>({
    year: initialAnchor.year,
    monthIndex: initialAnchor.monthIndex,
  });

  useEffect(() => {
    const parsed = selectedDate ? parseDateKey(selectedDate) : null;
    if (parsed) setViewMonth({ year: parsed.year, monthIndex: parsed.monthIndex });
  }, [selectedDate]);

  useEffect(() => {
    if (!open) return;
    const anchor = parseDateKey(selectedDate ?? latestDateKey ?? todayKey);
    if (anchor) setViewMonth({ year: anchor.year, monthIndex: anchor.monthIndex });
  }, [open, selectedDate, latestDateKey, todayKey]);

  useLayoutEffect(() => {
    if (!open) return;
    const syncPos = () => {
      const btn = triggerRef.current;
      if (!btn) return;
      const rect = btn.getBoundingClientRect();
      const popW = popoverRef.current?.offsetWidth ?? 328;
      const popH = popoverRef.current?.offsetHeight ?? 366;
      const left = Math.max(10, Math.min(rect.left, window.innerWidth - popW - 10));
      const openUp = rect.bottom + 8 + popH > window.innerHeight - 10 && rect.top - 8 - popH >= 10;
      const rawTop = openUp ? rect.top - 8 - popH : rect.bottom + 8;
      const top = Math.max(10, Math.min(rawTop, window.innerHeight - popH - 10));
      setPopPos({ top, left });
    };
    syncPos();
    window.addEventListener('resize', syncPos);
    window.addEventListener('scroll', syncPos, true);
    return () => {
      window.removeEventListener('resize', syncPos);
      window.removeEventListener('scroll', syncPos, true);
    };
  }, [open, viewMonth]);

  useEffect(() => {
    if (!open) return;
    const onDown = (event: PointerEvent) => {
      const node = event.target as Node;
      if (triggerRef.current?.contains(node) || popoverRef.current?.contains(node)) return;
      onOpenChange(false);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.stopPropagation();
        onOpenChange(false);
      }
    };
    window.addEventListener('pointerdown', onDown);
    window.addEventListener('keydown', onKey);
    return () => {
      window.removeEventListener('pointerdown', onDown);
      window.removeEventListener('keydown', onKey);
    };
  }, [open, onOpenChange]);

  const cells = useMemo(() => buildCalendarMonthGrid(viewMonth.year, viewMonth.monthIndex), [viewMonth]);
  const monthPrefix = formatYearMonthKey(viewMonth.year, viewMonth.monthIndex);
  const monthHasRecords = useMemo(
    () => sortedDatesAsc.some((dk) => dk.startsWith(monthPrefix)),
    [sortedDatesAsc, monthPrefix],
  );
  const selectedIdx = selectedDate ? sortedDatesAsc.indexOf(selectedDate) : -1;
  const canPrevDay = selectedDate ? selectedIdx > 0 : sortedDatesAsc.length > 0;
  const canNextDay = selectedDate ? selectedIdx >= 0 && selectedIdx < sortedDatesAsc.length - 1 : sortedDatesAsc.length > 0;
  const selectedInfo = selectedDate ? dateMap.get(selectedDate) : undefined;
  const monthHeading = lang === 'zh'
    ? `${viewMonth.year}年 ${String(viewMonth.monthIndex + 1).padStart(2, '0')}月`
    : `${monthNamesEn[viewMonth.monthIndex]} ${viewMonth.year}`;

  return (
    <div className="archive-calendar-bar" role="region" aria-label={copy.calendarFind}>
      <button
        type="button"
        className="button archive-date-pill"
        aria-pressed={selectedDate === null}
        onClick={() => onSelectDate(null)}
      >
        {copy.allDays} ({totalCount})
      </button>

      <div className="archive-calendar-controls">
        <button
          ref={triggerRef}
          type="button"
          className="button archive-date-pill archive-calendar-trigger"
          aria-expanded={open}
          aria-haspopup="dialog"
          aria-pressed={selectedDate !== null || open}
          onClick={() => onOpenChange(!open)}
        >
          <Calendar size={13} />
          <span>
            {selectedDate
              ? `${selectedDate}${selectedInfo ? ` (${selectedInfo.totalCount})` : ''}`
              : copy.calendarFind}
          </span>
          <ChevronDown size={13} />
        </button>

        {sortedDatesAsc.length > 1 && (
          <div className="archive-day-stepper" role="group" aria-label={copy.calendarFind}>
            <button
              type="button"
              className="icon-button archive-step-btn"
              disabled={!canPrevDay}
              title={copy.prevRecordDay}
              aria-label={copy.prevRecordDay}
              onClick={() => onSelectDate(stepRecordedDate(sortedDatesAsc, selectedDate, -1))}
            >
              <ChevronLeft size={14} />
            </button>
            <button
              type="button"
              className="icon-button archive-step-btn"
              disabled={!canNextDay}
              title={copy.nextRecordDay}
              aria-label={copy.nextRecordDay}
              onClick={() => onSelectDate(stepRecordedDate(sortedDatesAsc, selectedDate, 1))}
            >
              <ChevronRight size={14} />
            </button>
          </div>
        )}

        {selectedDate && (
          <button
            type="button"
            className="icon-button archive-step-btn"
            title={copy.clearDateFilter}
            aria-label={copy.clearDateFilter}
            onClick={() => onSelectDate(null)}
          >
            <X size={13} />
          </button>
        )}
      </div>

      {recentDatesDesc.length > 0 && (
        <div className="archive-recent-dates">
          {recentDatesDesc.map((dk) => {
            const info = dateMap.get(dk)!;
            return (
              <button
                key={dk}
                type="button"
                className="button archive-date-pill archive-date-pill--recent"
                aria-pressed={selectedDate === dk}
                onClick={() => onSelectDate(selectedDate === dk ? null : dk)}
              >
                {dk.slice(5)} · {info.avgScore !== null ? `${info.avgScore}${lang === 'zh' ? '分' : 'pt'}` : copy.limbShortHealthy} ({info.totalCount})
              </button>
            );
          })}
        </div>
      )}

      {open && typeof document !== 'undefined' && createPortal(
        <div
          ref={popoverRef}
          className="glass archive-calendar-popover"
          role="dialog"
          aria-modal="false"
          aria-label={copy.calendarFind}
          style={{ top: popPos.top, left: popPos.left }}
        >
          <header className="cal-head">
            <button
              type="button"
              className="icon-button cal-nav-btn"
              aria-label={copy.prevMonth}
              title={copy.prevMonth}
              onClick={() => setViewMonth((cur) => shiftMonth(cur.year, cur.monthIndex, -1))}
            >
              <ChevronLeft size={15} />
            </button>
            <strong>{monthHeading}</strong>
            <button
              type="button"
              className="icon-button cal-nav-btn"
              aria-label={copy.nextMonth}
              title={copy.nextMonth}
              onClick={() => setViewMonth((cur) => shiftMonth(cur.year, cur.monthIndex, 1))}
            >
              <ChevronRight size={15} />
            </button>
            {latestDateKey && (
              <button
                type="button"
                className="button cal-jump-btn"
                onClick={() => {
                  const p = parseDateKey(latestDateKey);
                  if (p) setViewMonth({ year: p.year, monthIndex: p.monthIndex });
                  onSelectDate(latestDateKey);
                  onOpenChange(false);
                }}
              >
                {copy.jumpLatestDate}
              </button>
            )}
          </header>

          <div className="cal-weekdays" aria-hidden="true">
            {(lang === 'zh' ? weekdaysZh : weekdaysEn).map((w) => (
              <span key={w}>{w}</span>
            ))}
          </div>

          <div className="cal-grid">
            {cells.map((cell) => {
              const info = dateMap.get(cell.dateKey);
              const hasData = Boolean(info && info.totalCount > 0);
              const isSelected = selectedDate === cell.dateKey;
              const isToday = todayKey === cell.dateKey;
              const tip = info
                ? `${cell.dateKey} · ${info.totalCount} ${info.totalCount === 1 ? copy.recording : copy.recordings}${info.avgScore !== null ? ` · ${info.avgScore}/100` : ''}`
                : cell.dateKey;

              return (
                <button
                  key={cell.dateKey}
                  type="button"
                  className="cal-cell"
                  disabled={!hasData}
                  data-outside={!cell.inCurrentMonth || undefined}
                  data-has-data={hasData || undefined}
                  data-today={isToday || undefined}
                  aria-pressed={isSelected}
                  title={tip}
                  onClick={() => {
                    onSelectDate(isSelected ? null : cell.dateKey);
                    onOpenChange(false);
                  }}
                >
                  <span className="cal-day-num">{cell.day}</span>
                  {info && (
                    <span className="cal-day-dots" aria-hidden="true">
                      {info.pareticCount > 0 && <i className="cal-dot cal-dot--paretic" />}
                      {info.healthyCount > 0 && <i className="cal-dot cal-dot--healthy" />}
                      <b className="cal-day-count">{info.totalCount}</b>
                    </span>
                  )}
                </button>
              );
            })}
          </div>

          {!monthHasRecords && <p className="cal-empty-month">{copy.calendarEmptyMonth}</p>}

          <footer className="cal-foot">
            <div className="cal-legend">
              <span><i className="cal-dot cal-dot--paretic" />{copy.calendarLegendParetic}</span>
              <span><i className="cal-dot cal-dot--healthy" />{copy.calendarLegendHealthy}</span>
            </div>
            {selectedDate && (
              <button
                type="button"
                className="button cal-clear-btn"
                onClick={() => {
                  onSelectDate(null);
                  onOpenChange(false);
                }}
              >
                {copy.clearDateFilter}
              </button>
            )}
          </footer>
        </div>,
        document.body,
      )}
    </div>
  );
}
