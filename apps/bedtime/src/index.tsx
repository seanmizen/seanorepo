import { type FC, StrictMode, useCallback, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { ApiError, api, type Config, type Me } from './api';
import { Home } from './home';
import { Login } from './login';
import { Player } from './player';
import './index.css';

/** The token of a sign-in link is in the fragment, so no server log holds it. */
const takeHash = () => {
  const hash = window.location.hash.slice(1);
  if (hash) history.replaceState(null, '', window.location.pathname);
  return hash;
};

const App: FC = () => {
  const [config, setConfig] = useState<Config | null>(null);
  const [me, setMe] = useState<Me | null>(null);
  const [storyId, setStoryId] = useState<string | null>(null);
  const [message, setMessage] = useState('');
  const [failed, setFailed] = useState('');

  const refresh = useCallback(async () => {
    const next = await api.me();
    setMe(next);
    return next;
  }, []);

  useEffect(() => {
    const boot = async () => {
      const hash = takeHash();
      try {
        setConfig(await api.config());
        if (hash.startsWith('verify=')) {
          try {
            await api.verify(hash.slice('verify='.length));
          } catch (err) {
            setMessage((err as ApiError).message);
          }
        }
        const first = await refresh();
        if (hash === 'paid' && first.user) {
          setMessage('Thank you. Your pictures arrive in a few seconds.');
          // The tokens come from the Stripe webhook, a moment after the payment.
          for (let i = 0; i < 5; i++) {
            await new Promise((done) => setTimeout(done, 2000));
            if ((await refresh()).tokens > first.tokens) {
              setMessage('Your pictures are here.');
              break;
            }
          }
        }
      } catch (err) {
        setFailed(
          err instanceof ApiError ? err.message : 'The page could not start.',
        );
      }
    };
    boot();
  }, [refresh]);

  if (failed) {
    return (
      <main className="page">
        <h1 className="brand">Bedtime</h1>
        <p className="notice notice-error">{failed}</p>
        <button
          type="button"
          className="button"
          onClick={() => window.location.reload()}
        >
          Try again
        </button>
      </main>
    );
  }
  if (!config || !me) return <main className="page page-quiet">…</main>;
  if (!me.user)
    return (
      <Login message={message} onDevLink={() => window.location.reload()} />
    );
  if (storyId) {
    return (
      <Player
        storyId={storyId}
        config={config}
        onLeave={() => {
          setStoryId(null);
          refresh();
        }}
      />
    );
  }
  return (
    <Home
      config={config}
      me={me}
      message={message}
      onOpen={setStoryId}
      onTokens={refresh}
      onSignOut={async () => {
        await api.logout();
        await refresh();
      }}
    />
  );
};

const root = document.getElementById('root');
if (!root) throw new Error('index.html has no #root');

createRoot(root).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
