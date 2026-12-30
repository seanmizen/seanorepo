/** A fixed-window limit in memory: at most `limit` calls for each key in each window. */
const createRateLimiter = (
  limit: number,
  windowMs: number,
  now: () => number = Date.now,
) => {
  const windows = new Map<string, { start: number; count: number }>();
  return {
    allow: (key: string) => {
      const at = now();
      const current = windows.get(key);
      if (!current || at - current.start >= windowMs) {
        // The map must not grow with each address that calls one time.
        if (windows.size > 10_000) windows.clear();
        windows.set(key, { start: at, count: 1 });
        return true;
      }
      current.count += 1;
      return current.count <= limit;
    },
  };
};

export { createRateLimiter };
