import type { CSSProperties } from 'react';
import './loaders.css';

const nth = (i: number) => ({ '--i': i }) as CSSProperties;

/**
 * The line loader (REQ-HABITS-041): the top border of a part that loads while
 * the page around it stays. In a card, it goes first.
 */
export const LoadLine = () => (
  <output className="load-line" aria-label="Loading">
    {[0, 1, 2, 3, 4, 5, 6].map((i) => (
      <i key={i} style={nth(i)} />
    ))}
  </output>
);

/** The boxes of icon.svg, with its gap between them. */
const BOXES = [
  [0, 0],
  [16.8, 0],
  [0, 16.8],
  [16.8, 16.8],
];

/** The four boxes with their ticks. The CSS of the parent moves them. */
export const Boxes = ({ size }: { size: number }) => (
  <svg width={size} height={size} viewBox="0 0 29.8 29.8" aria-hidden="true">
    {BOXES.map(([x, y], i) => (
      <g key={`${x} ${y}`} style={nth(i)}>
        <rect
          className="edge"
          x={x + 1}
          y={y + 1}
          width="11"
          height="11"
          rx="2.6"
          strokeWidth="1.6"
        />
        <rect className="full" x={x} y={y} width="13" height="13" rx="3.3" />
        <path
          d={`M${x + 3.1} ${y + 6.8}l2.4 2.3 4.5-4.9`}
          pathLength="1"
          strokeWidth="1.9"
          strokeLinejoin="round"
        />
      </g>
    ))}
  </svg>
);

/** The icon loader (REQ-HABITS-041), for a screen with nothing to show yet. */
export const LoadTicks = ({ size = 64 }: { size?: number }) => (
  <output className="load-ticks" aria-label="Loading">
    <Boxes size={size} />
  </output>
);

/** The icon loader on a page that has only its heading yet. */
export const LoadBody = () => (
  <div className="load-body">
    <LoadTicks />
  </div>
);

export const LoadPage = () => (
  <main className="page load-page">
    <LoadTicks />
  </main>
);

/**
 * The content of a button that saves (REQ-HABITS-041): the edge of one box
 * runs round, then the box gets its tick. The two texts share one place, so
 * the box does not move when the text changes.
 */
export const SaveBox = ({
  done,
  busyText,
  doneText,
}: {
  done: boolean;
  busyText: string;
  doneText: string;
}) => (
  <span className={done ? 'save-box done' : 'save-box'}>
    <svg width="22" height="22" viewBox="0 0 24 24" aria-hidden="true">
      <rect className="edge" x="3" y="3" width="18" height="18" rx="5" />
      <rect
        className="run"
        x="3"
        y="3"
        width="18"
        height="18"
        rx="5"
        pathLength="1"
      />
      <path d="M7.5 12.5l3 3 6-6.5" pathLength="1" />
    </svg>
    <output className="save-text">
      <span aria-hidden={done}>{busyText}</span>
      <span aria-hidden={!done}>{doneText}</span>
    </output>
  </span>
);
