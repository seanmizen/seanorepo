import { useEffect, useRef, useState } from 'react';
import { block } from './route';

/**
 * Holds the user on the page while `dirty` is true (REQ-HABITS-038). A way
 * out sets `leave`: show the question, then call it to go. `release` stops
 * the hold, for a page that saved.
 */
export const useUnsaved = (dirty: boolean, fallback: string) => {
  const [leave, setLeave] = useState<(() => void) | null>(null);
  const free = useRef<() => void>(() => undefined);
  useEffect(() => {
    if (!dirty) return;
    free.current = block((go) => setLeave(() => go), fallback);
    return () => free.current();
  }, [dirty, fallback]);
  return {
    leave,
    stay: () => setLeave(null),
    release: () => free.current(),
  };
};

/** The question before the user leaves. */
export const LeaveSheet = ({
  title,
  text,
  save,
  leaveText,
  onLeave,
  onStay,
}: {
  title: string;
  text: string;
  save?: { text: string; onSave: () => void };
  leaveText: string;
  onLeave: () => void;
  onStay: () => void;
}) => (
  <div className="dim">
    <div
      className="sheet"
      role="dialog"
      aria-modal="true"
      aria-labelledby="leave"
    >
      <h2 id="leave">{title}</h2>
      <p className="muted small">{text}</p>
      {save && (
        <button type="button" className="btn" onClick={save.onSave}>
          {save.text}
        </button>
      )}
      <button
        type="button"
        className={save ? 'link center-link red' : 'btn danger'}
        onClick={onLeave}
      >
        {leaveText}
      </button>
      <button type="button" className="link center-link" onClick={onStay}>
        Stay on this page
      </button>
    </div>
  </div>
);
