import { useEffect, useRef, useState } from 'react';
import { Check, MessageSquarePlus, RotateCcw, Trash2, X } from 'lucide-react';
import type { AnnotationTag, Answer, Outcome, TrialAnnotation } from '../model';
import type { Lang, Labels } from '../text';
import { annotationTagLabels, type ArchiveText } from './archive';

const quickTags: readonly AnnotationTag[] = [
  'shrug',
  'trunk_lean',
  'elbow_deficit',
  'grip_slip',
  'fatigue_tremor',
];

const outcomeKeys = ['success', 'drop', 'assist'] as const;
const outcomeAnswers: readonly Answer[] = ['yes', 'no', 'unknown'];

export function ClinicalNotesDrawer({
  open,
  onClose,
  positionMs,
  annotations,
  clinicalNote,
  prescription,
  outcome,
  reviewed,
  canSave,
  saving,
  saveError,
  lang,
  labels,
  copy,
  onSeek,
  onDirtyChange,
  onSaveAll,
}: {
  open: boolean;
  onClose: () => void;
  positionMs: number;
  annotations: readonly TrialAnnotation[];
  clinicalNote: string;
  prescription: string;
  outcome: Outcome;
  reviewed: boolean;
  canSave: boolean;
  saving: boolean;
  saveError?: string;
  lang: Lang;
  labels: Labels;
  copy: ArchiveText;
  onSeek: (atMs: number) => void;
  onDirtyChange?: (dirty: boolean) => void;
  onSaveAll: (next: {
    annotations: TrialAnnotation[];
    clinicalNote: string;
    prescription: string;
    outcome: Outcome;
    reviewed: boolean;
  }) => Promise<boolean>;
}) {
  const [selectedTag, setSelectedTag] = useState<AnnotationTag>('shrug');
  const [draftNote, setDraftNote] = useState('');
  const [noteText, setNoteText] = useState(clinicalNote);
  const [rxText, setRxText] = useState(prescription);
  const [outcomeDraft, setOutcomeDraft] = useState<Outcome>(outcome);
  const [savedNotice, setSavedNotice] = useState(false);
  const savedTimerRef = useRef<number | undefined>(undefined);

  useEffect(() => {
    setNoteText(clinicalNote);
    setRxText(prescription);
  }, [clinicalNote, prescription]);

  useEffect(() => {
    setOutcomeDraft(outcome);
  }, [outcome]);

  useEffect(() => () => {
    if (savedTimerRef.current) window.clearTimeout(savedTimerRef.current);
  }, []);

  const dirtyNotes =
    noteText !== clinicalNote ||
    rxText !== prescription ||
    outcomeDraft.success !== outcome.success ||
    outcomeDraft.drop !== outcome.drop ||
    outcomeDraft.assist !== outcome.assist;

  useEffect(() => {
    onDirtyChange?.(dirtyNotes);
  }, [dirtyNotes, onDirtyChange]);

  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);

  if (!open) return null;

  const tagLabels = annotationTagLabels[lang];
  const sorted = [...annotations].sort((a, b) => a.atMs - b.atMs);

  function flashSaved() {
    setSavedNotice(true);
    if (savedTimerRef.current) window.clearTimeout(savedTimerRef.current);
    savedTimerRef.current = window.setTimeout(() => setSavedNotice(false), 2000);
  }

  async function addMarker() {
    if (!canSave || saving) return;
    const ann: TrialAnnotation = {
      id: `ann-${Date.now()}-${Math.random().toString(16).slice(2, 6)}`,
      atMs: Math.max(0, Math.round(positionMs)),
      tag: selectedTag,
      note: draftNote.trim(),
      createdAt: Date.now(),
    };
    const nextList = [...annotations, ann].sort((a, b) => a.atMs - b.atMs);
    const ok = await onSaveAll({
      annotations: nextList,
      clinicalNote,
      prescription,
      outcome,
      reviewed,
    });
    if (ok) {
      setDraftNote('');
      flashSaved();
    }
  }

  async function removeMarker(id: string) {
    if (!canSave || saving) return;
    const nextList = annotations.filter((a) => a.id !== id);
    const ok = await onSaveAll({
      annotations: nextList,
      clinicalNote,
      prescription,
      outcome,
      reviewed,
    });
    if (ok) flashSaved();
  }

  async function commitNotes(nextReviewed: boolean) {
    if (!canSave || saving) return;
    const ok = await onSaveAll({
      annotations: [...annotations],
      clinicalNote: noteText,
      prescription: rxText,
      outcome: outcomeDraft,
      reviewed: nextReviewed,
    });
    if (ok) flashSaved();
  }

  return (
    <aside className="glass clinical-drawer" role="dialog" aria-modal="false" aria-label={copy.annotationsTitle}>
      <header className="clinical-drawer-head">
        <div className="clinical-drawer-title">
          <MessageSquarePlus size={16} />
          <h2>{copy.annotationsTitle}</h2>
        </div>
        <button type="button" className="icon-button" aria-label={copy.cancel} onClick={onClose}>
          <X size={16} />
        </button>
      </header>

      <div className="clinical-drawer-body">
        <section className="well drawer-section">
          <div className="drawer-section-head">
            <span>{copy.addAnnotation}</span>
            <span className="chip">{(positionMs / 1000).toFixed(3)} s</span>
          </div>
          <div className="tag-pill-grid" role="group" aria-label={copy.addAnnotation}>
            {quickTags.map((tag) => (
              <button
                key={tag}
                type="button"
                className="button tag-quick-pill"
                aria-pressed={selectedTag === tag}
                onClick={() => setSelectedTag(tag)}
              >
                {tagLabels[tag]}
              </button>
            ))}
          </div>
          <div className="drawer-add-row">
            <input
              type="text"
              value={draftNote}
              maxLength={120}
              placeholder={copy.notePlaceholder}
              onChange={(event) => setDraftNote(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === 'Enter' && canSave && !saving) {
                  event.preventDefault();
                  void addMarker();
                }
              }}
            />
            <button type="button" className="button btn-primary" disabled={!canSave || saving} onClick={() => void addMarker()}>
              {copy.addNoteBtn}
            </button>
          </div>
        </section>

        <section className="drawer-annotations-list">
          {sorted.length === 0 ? (
            <p className="drawer-empty">{copy.noAnnotations}</p>
          ) : (
            <ul>
              {sorted.map((ann) => {
                const fullText = ann.note || tagLabels[ann.tag];
                return (
                  <li key={ann.id} className="well drawer-ann-item">
                    <button type="button" className="drawer-ann-jump" title={fullText} onClick={() => onSeek(ann.atMs)}>
                      <span className="drawer-ann-meta">
                        <span className="drawer-ann-time">{(ann.atMs / 1000).toFixed(2)} s</span>
                        <span className="drawer-ann-tag" data-tag={ann.tag}>{tagLabels[ann.tag]}</span>
                      </span>
                      <span className="drawer-ann-text">{fullText}</span>
                    </button>
                    {canSave && (
                      <button
                        type="button"
                        className="icon-button drawer-ann-del"
                        disabled={saving}
                        aria-label="Delete"
                        onClick={() => void removeMarker(ann.id)}
                      >
                        <Trash2 size={13} />
                      </button>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
        </section>

        <section className="well drawer-section drawer-outcome-box">
          <div className="drawer-section-head">
            <span>{labels.outcome}</span>
            <small className="drawer-outcome-sub">{labels.manual}</small>
          </div>
          <div className="drawer-outcome-grid">
            {outcomeKeys.map((key) => (
              <div key={key} className="drawer-outcome-row">
                <span>{labels[key]}</span>
                <div className="flow-segment drawer-outcome-seg" role="group" aria-label={labels[key]}>
                  {outcomeAnswers.map((ans) => (
                    <button
                      key={ans}
                      type="button"
                      disabled={!canSave || saving}
                      aria-pressed={outcomeDraft[key] === ans}
                      onClick={() => setOutcomeDraft((cur) => ({ ...cur, [key]: ans }))}
                    >
                      {labels[ans]}
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </section>

        <section className="well drawer-section drawer-notes-box">
          <label className="drawer-field">
            <span>{copy.clinicianNote}</span>
            <textarea
              rows={3}
              value={noteText}
              maxLength={400}
              placeholder={copy.noteAreaPlaceholder}
              onChange={(event) => setNoteText(event.target.value)}
            />
          </label>
          <label className="drawer-field">
            <span>{copy.prescription}</span>
            <textarea
              rows={2}
              value={rxText}
              maxLength={320}
              placeholder={copy.rxAreaPlaceholder}
              onChange={(event) => setRxText(event.target.value)}
            />
          </label>
        </section>
      </div>

      {saveError && <p className="drawer-save-error" role="alert">{saveError}</p>}

      <footer className="clinical-drawer-foot">
        {savedNotice && !saveError && <span className="drawer-saved-pill"><Check size={13} />{copy.notesSaved}</span>}
        <button
          type="button"
          className="button"
          disabled={!canSave || saving || !dirtyNotes}
          onClick={() => void commitNotes(reviewed)}
        >
          {copy.saveNotes}
        </button>
        {reviewed ? (
          <button
            type="button"
            className="button"
            disabled={!canSave || saving}
            onClick={() => void commitNotes(false)}
          >
            <RotateCcw size={13} />{copy.unmarkReviewed}
          </button>
        ) : (
          <button
            type="button"
            className="button btn-primary"
            disabled={!canSave || saving}
            onClick={() => void commitNotes(true)}
          >
            <Check size={14} />{copy.saveAndReview}
          </button>
        )}
      </footer>
    </aside>
  );
}
