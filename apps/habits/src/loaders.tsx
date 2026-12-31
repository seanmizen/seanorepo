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

/** The icon loader (REQ-HABITS-041), for a page with nothing on it yet. */
export const LoadTicks = ({ size = 64 }: { size?: number }) => (
  <output className="load-ticks" aria-label="Loading">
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
  </output>
);

export const LoadPage = () => (
  <main className="page load-page">
    <LoadTicks />
  </main>
);
