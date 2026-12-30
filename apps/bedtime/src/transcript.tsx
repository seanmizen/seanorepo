import { type FC, useLayoutEffect, useRef, useState } from 'react';
import type { Line } from './api';

/** Words that the server does not have (yet). */
type Unsent = { id: number; text: string; failed: boolean };

type Props = { lines: Line[]; unsent: Unsent[]; interim: string };

/** This near to the end (px) counts as the end. */
const NEAR = 24;

/**
 * All the words of the story. They fade away at the top, and a scroll shows
 * them again. New words keep the list at its end, but not while the person
 * reads older words.
 */
const Transcript: FC<Props> = ({ lines, unsent, interim }) => {
  const box = useRef<HTMLElement>(null);
  const words = useRef<HTMLDivElement>(null);
  const atEnd = useRef(true);
  const lastTop = useRef(0);
  const [reading, setReading] = useState(false);

  const toEnd = () => {
    if (box.current) box.current.scrollTop = box.current.scrollHeight;
  };

  // New words change the size of the list. A turn of the phone does too.
  useLayoutEffect(() => {
    const observer = new ResizeObserver(() => atEnd.current && toEnd());
    if (box.current) observer.observe(box.current);
    if (words.current) observer.observe(words.current);
    return () => observer.disconnect();
  }, []);

  return (
    <div className="transcript">
      <section
        ref={box}
        className="transcript-scroll"
        aria-label="The words of the story"
        // biome-ignore lint/a11y/noNoninteractiveTabindex: the arrow keys scroll it.
        tabIndex={0}
        onScroll={(event) => {
          const el = event.currentTarget;
          const near = el.scrollHeight - el.scrollTop - el.clientHeight < NEAR;
          // Words can come before this event. Only a move up leaves the end.
          const up = el.scrollTop < lastTop.current;
          lastTop.current = el.scrollTop;
          atEnd.current = near || (atEnd.current && !up);
          setReading(!atEnd.current);
        }}
      >
        <div ref={words}>
          {lines.map((line) => (
            <p key={line.id}>{line.text}</p>
          ))}
          {unsent.map((line) => (
            <p key={`u${line.id}`} className={line.failed ? 'failed' : ''}>
              {line.text}
              {line.failed && <small> (not sent)</small>}
            </p>
          ))}
          {interim && <p className="interim">{interim}</p>}
        </div>
      </section>
      {reading && (
        <button
          type="button"
          className="chip transcript-end"
          onClick={() => {
            atEnd.current = true;
            toEnd();
          }}
        >
          Newest words ↓
        </button>
      )}
    </div>
  );
};

export type { Unsent };
export { Transcript };
