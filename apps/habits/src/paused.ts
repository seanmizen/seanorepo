import { createContext } from 'react';

/** True for a day with tracking off (REQ-HABITS-011). Main gives the value. */
export const PausedContext = createContext<(date: string) => boolean>(
  () => false,
);
