import { StrictMode, useCallback, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { Devices } from './Devices';
import { PanelView } from './PanelView';
import './index.css';

/** The kiosk token of this browser, after pairing. */
const TOKEN_KEY = 'house-kiosk-token';

/**
 * The panel for a screen. With a kiosk token: the whole dashboard. With no
 * token: the public data (time, weather, trains) and no rooms.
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
            <a href="/admin">Admin</a>
          </p>
        </div>
      )}
    </main>
  );
};

const adminSource = () => ({ url: '/api/house/admin/dashboard', headers: {} });

const AdminNav = () => (
  <nav className="nav">
    <a href="/admin">Dashboard</a>
    <a href="/admin/devices">Devices</a>
    <a href="/">Screen</a>
  </nav>
);

const App = () => {
  const path = window.location.pathname.replace(/\/+$/, '');
  if (path === '/admin/devices') {
    return (
      <>
        <AdminNav />
        <Devices />
      </>
    );
  }
  if (path === '/admin') {
    return (
      <>
        <AdminNav />
        <main className="screen with-nav">
          <PanelView source={adminSource} />
        </main>
      </>
    );
  }
  return <Kiosk />;
};

const root = document.getElementById('root');
if (root) {
  createRoot(root).render(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
