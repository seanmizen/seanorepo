import { type FC, useEffect, useState } from 'react';
import { ApiError, api, type Config, type Me, type StorySummary } from './api';
import { browserCanListen } from './listen';

type Props = {
  config: Config;
  me: Me;
  message: string;
  onOpen: (storyId: string) => void;
  onTokens: () => Promise<unknown>;
  onSignOut: () => void;
};

const pounds = (pence: number) =>
  new Intl.NumberFormat('en-GB', { style: 'currency', currency: 'GBP' }).format(
    pence / 100,
  );

const Home: FC<Props> = ({
  config,
  me,
  message,
  onOpen,
  onTokens,
  onSignOut,
}) => {
  const [stories, setStories] = useState<StorySummary[] | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');

  useEffect(() => {
    api
      .stories()
      .then((answer) => setStories(answer.stories))
      .catch((err: ApiError) => setError(err.message));
  }, []);

  const guard = async (name: string, work: () => Promise<void>) => {
    setBusy(name);
    setError('');
    try {
      await work();
    } catch (err) {
      setError(
        err instanceof ApiError ? err.message : 'That did not work. Try again.',
      );
    } finally {
      setBusy('');
    }
  };

  const start = () =>
    guard('start', async () => {
      // A browser with no speech recognition starts with typed words.
      const story = await api.createStory(
        browserCanListen() ? {} : { listen: 'typed' },
      );
      onOpen(story.id);
    });

  const buy = (packId: string) =>
    guard(packId, async () => {
      const answer = await api.checkout(packId);
      if (answer.url) window.location.assign(answer.url);
      else await onTokens();
    });

  return (
    <main className="page">
      <header className="bar">
        <h1 className="brand brand-small">Bedtime</h1>
        <span className="tokens" title="One picture uses one token">
          {me.tokens} pictures left
        </span>
      </header>

      {message && <p className="notice">{message}</p>}
      {error && <p className="notice notice-error">{error}</p>}

      <button
        type="button"
        className="button button-big"
        onClick={start}
        disabled={busy !== ''}
      >
        {busy === 'start' ? 'Starting…' : 'Start a story'}
      </button>
      <p className="small center">
        Put the phone where the child can see it, and tell your story. Say
        “let’s design …” to make a character.
      </p>

      {stories && stories.length > 0 && (
        <section>
          <h2>Your stories</h2>
          <ul className="shelf">
            {stories.map((story) => (
              <li key={story.id}>
                <button
                  type="button"
                  className="book"
                  onClick={() => onOpen(story.id)}
                >
                  {story.cover ? (
                    <img src={story.cover} alt="" />
                  ) : (
                    <span className="book-empty" />
                  )}
                  <span className="book-title">{story.title}</span>
                  <span className="small">{story.scenes} pictures</span>
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section>
        <h2>More pictures</h2>
        {config.payments === 'off' ? (
          <p className="small">Payments are not open yet.</p>
        ) : (
          <ul className="packs">
            {config.packs.map((pack) => (
              <li key={pack.id}>
                <button
                  type="button"
                  className="pack"
                  onClick={() => buy(pack.id)}
                  disabled={busy !== ''}
                >
                  <strong>{pack.label}</strong>
                  <span>
                    {config.payments === 'dev'
                      ? 'free (development)'
                      : pounds(pack.pence)}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        )}
        <p className="small">
          One picture uses one token. A story of 10 minutes uses about 60.
          Payment is by Stripe.
        </p>
      </section>

      <footer className="foot small">
        {me.user?.email} ·{' '}
        <button type="button" className="link" onClick={onSignOut}>
          Sign out
        </button>
      </footer>
    </main>
  );
};

export { Home };
