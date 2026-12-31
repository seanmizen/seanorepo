import { createContext, useContext } from 'react';
import type { FindBy } from './api';

/** Who can find the signed-in user (REQ-HABITS-034). */
export const FindContext = createContext<{
  findBy: FindBy;
  /** The user did not see the note about the search yet. */
  note: boolean;
  /** After the server saved a change. */
  changed: (findBy: FindBy) => void;
}>({ findBy: 'everyone', note: false, changed: () => undefined });

export const useFind = () => useContext(FindContext);
