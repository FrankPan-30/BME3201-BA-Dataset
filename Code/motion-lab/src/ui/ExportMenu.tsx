import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { ChevronDown, Download, FileJson, FileSpreadsheet, FileText, Video } from 'lucide-react';
import type { PdfExportResult } from '../export/exportReport';
import type { ArchiveText } from './archive';

export type ExportMenuProps = {
  copy: ArchiveText;
  hasVideo?: boolean;
  onExportPdf: () => Promise<PdfExportResult | void> | PdfExportResult | void;
  onExportCsv: () => Promise<boolean | void> | boolean | void;
  onExportJson: () => Promise<boolean | void> | boolean | void;
  onExportVideo?: () => Promise<boolean | void> | boolean | void;
};

export function ExportMenu({ copy, hasVideo = false, onExportPdf, onExportCsv, onExportJson, onExportVideo }: ExportMenuProps) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [menuPos, setMenuPos] = useState<{ top: number; left: number }>({ top: 0, left: 0 });
  const [feedback, setFeedback] = useState<{ tone: 'ok' | 'err'; text: string; top: number; right: number } | null>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);
  const feedbackTimerRef = useRef<number | undefined>(undefined);

  useEffect(() => () => {
    if (feedbackTimerRef.current) window.clearTimeout(feedbackTimerRef.current);
  }, []);

  function notify(tone: 'ok' | 'err', text: string) {
    const rect = triggerRef.current?.getBoundingClientRect();
    const top = rect ? Math.min(window.innerHeight - 40, rect.bottom + 8) : 56;
    const right = rect ? Math.max(12, window.innerWidth - rect.right) : 16;
    setFeedback({ tone, text, top, right });
    if (feedbackTimerRef.current) window.clearTimeout(feedbackTimerRef.current);
    feedbackTimerRef.current = window.setTimeout(() => setFeedback(null), tone === 'err' ? 4200 : 2400);
  }

  useLayoutEffect(() => {
    if (!open) return;
    const syncPos = () => {
      const btn = triggerRef.current;
      if (!btn) return;
      const rect = btn.getBoundingClientRect();
      const menuW = menuRef.current?.offsetWidth ?? 210;
      const menuH = menuRef.current?.offsetHeight ?? 160;
      const left = Math.max(8, Math.min(rect.right - menuW, window.innerWidth - menuW - 8));
      const openUp = rect.bottom + 6 + menuH > window.innerHeight - 8 && rect.top - 6 - menuH >= 8;
      const rawTop = openUp ? rect.top - 6 - menuH : rect.bottom + 6;
      const top = Math.max(8, Math.min(rawTop, window.innerHeight - menuH - 8));
      setMenuPos({ top, left });
    };
    syncPos();
    window.addEventListener('resize', syncPos);
    window.addEventListener('scroll', syncPos, true);
    return () => {
      window.removeEventListener('resize', syncPos);
      window.removeEventListener('scroll', syncPos, true);
    };
  }, [open, hasVideo]);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent) => {
      const node = event.target as Node;
      if (triggerRef.current?.contains(node) || menuRef.current?.contains(node)) return;
      setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    window.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('keydown', onKeyDown);
    return () => {
      window.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [open]);

  async function runPdf() {
    setBusy(true);
    try {
      const res = await onExportPdf();
      if (res?.status === 'saved') notify('ok', copy.exportSaved);
      else if (res?.status === 'printed') notify('ok', copy.exportPrinted);
      else if (res?.status === 'error') notify('err', `${copy.exportFailed}: ${res.error ?? ''}`.trim());
    } catch (error) {
      notify('err', `${copy.exportFailed}: ${error instanceof Error ? error.message : String(error)}`);
    } finally {
      setBusy(false);
      setOpen(false);
    }
  }

  async function runSimple(fn: () => Promise<boolean | void> | boolean | void, okText: string) {
    setOpen(false);
    try {
      const result = await fn();
      if (result !== false) notify('ok', okText);
      else notify('err', copy.exportFailed);
    } catch (error) {
      notify('err', `${copy.exportFailed}: ${error instanceof Error ? error.message : String(error)}`);
    }
  }

  return (
    <div className="export-menu-wrap">
      <button
        ref={triggerRef}
        type="button"
        className="button toolbar-sub-btn export-trigger"
        aria-haspopup="menu"
        aria-expanded={open}
        disabled={busy}
        onClick={() => setOpen((cur) => !cur)}
      >
        <Download size={14} />
        <span>{copy.exportBtn}</span>
        <ChevronDown size={13} />
      </button>
      {open && typeof document !== 'undefined' && createPortal(
        <div
          ref={menuRef}
          className="glass export-dropdown export-dropdown--portal"
          role="menu"
          style={{ top: menuPos.top, left: menuPos.left }}
        >
          <button type="button" className="export-item" role="menuitem" disabled={busy} onClick={() => void runPdf()}>
            <FileText size={14} /><span>{copy.exportPdf}</span>
          </button>
          <button type="button" className="export-item" role="menuitem" onClick={() => void runSimple(onExportCsv, copy.exportCsvDone)}>
            <FileSpreadsheet size={14} /><span>{copy.exportCsv}</span>
          </button>
          <button type="button" className="export-item" role="menuitem" onClick={() => void runSimple(onExportJson, copy.exportJsonDone)}>
            <FileJson size={14} /><span>{copy.exportJson}</span>
          </button>
          {onExportVideo && (
            <button
              type="button"
              className="export-item"
              role="menuitem"
              disabled={!hasVideo}
              onClick={() => void runSimple(onExportVideo, copy.exportVideoDone)}
            >
              <Video size={14} /><span>{copy.exportVideo}</span>
            </button>
          )}
        </div>,
        document.body,
      )}
      {feedback && typeof document !== 'undefined' && createPortal(
        <div
          className="export-feedback"
          role={feedback.tone === 'err' ? 'alert' : 'status'}
          data-tone={feedback.tone}
          style={{ top: feedback.top, right: feedback.right }}
        >
          {feedback.text}
        </div>,
        document.body,
      )}
    </div>
  );
}
