/** The colours of the page (REQ-HABITS-025). Each device has its own choice. */
export const THEMES = ['light', 'dark', 'auto'] as const;
export type Theme = (typeof THEMES)[number];

export const getTheme = (): Theme => {
  try {
    const saved = localStorage.getItem('theme');
    return THEMES.find((t) => t === saved) ?? 'light';
  } catch {
    return 'light';
  }
};

/** The script in index.html reads the choice and sets the colours. */
export const saveTheme = (theme: Theme) => {
  try {
    localStorage.setItem('theme', theme);
  } catch {
    // This browser keeps nothing, so the page stays light.
  }
  window.dispatchEvent(new Event('theme'));
};
