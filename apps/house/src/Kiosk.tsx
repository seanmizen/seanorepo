import { useCallback, useState } from 'react';
import { PanelView } from './PanelView';

/** The kiosk token of this browser, after pairing. */
const TOKEN_KEY = 'house-kiosk-token';

/**
 * The panel for a screen with no Access. With a kiosk token: the whole
 * panel. With no token: the public data (time, weather, trains) and no
 * rooms.
 */
const Kiosk = () => {
  const [token, setToken] = useState(() => localStorage.getItem(TOKEN_KEY));
  const [open, setOpen] = useState(false);
  const [code, setCode] = useState('');
  const [message, setMessage] = useState<string | null>(null);

  const source = useCallback(
    (): { url: string; headers: Record<string, string> } =>
      token
        ? {
            url: '/api/house/dashboard',
            headers: { authorization: `Bearer ${token}` },
          }
        : { url: '/api/house/public', headers: {} },
    [token],
  );

  const forget = () => {
    localStorage.removeItem(TOKEN_KEY);
    setToken(null);
  };

  const pair = async (e: React.FormEvent) => {
    e.preventDefault();
    setMessage(null);
    const res = await fetch('/api/house/pair', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code }),
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok) {
      setMessage(body.error ?? `HTTP ${res.status}`);
      return;
    }
    if (body.device?.role !== 'kiosk') {
      setMessage('That code is for a sensor. Make a kiosk code.');
      return;
    }
    localStorage.setItem(TOKEN_KEY, body.token);
    setToken(body.token);
    setCode('');
    setOpen(false);
  };

  return (
    <main className="screen">
      {/* A new token gives a new source, so the panel starts again. */}
      <PanelView key={token ?? 'public'} source={source} onRefused={forget} />
      <button
        type="button"
        className="corner"
        onClick={() => setOpen(!open)}
        aria-expanded={open}
      >
        {token ? 'paired' : 'pair'}
      </button>
      {open && (
        <div className="sheet">
          {token ? (
            <>
              <p>This screen has a kiosk token.</p>
              <button type="button" onClick={forget}>
                Forget the token
              </button>
            </>
          ) : (
            <form onSubmit={pair}>
              <p>
                The screen shows the public data. Enter a kiosk pairing code to
                show the rooms too.
              </p>
              <input
                value={code}
                onChange={(e) => setCode(e.target.value)}
                placeholder="ABCD-EFGH"
                autoComplete="off"
                aria-label="Pairing code"
              />
              <button type="submit">Pair</button>
              {message && <p className="error">{message}</p>}
            </form>
          )}
          <p>
            <a href="/admin">Dashboard</a>
          </p>
        </div>
      )}
    </main>
  );
};

export { Kiosk };
