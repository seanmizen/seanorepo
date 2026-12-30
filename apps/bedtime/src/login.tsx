import { type FC, type FormEvent, useState } from 'react';
import { ApiError, api } from './api';

type Props = { message: string; onDevLink: () => void };

const Login: FC<Props> = ({ message, onDevLink }) => {
  const [email, setEmail] = useState('');
  const [state, setState] = useState<'idle' | 'sending' | 'sent'>('idle');
  const [error, setError] = useState(message);
  const [devLink, setDevLink] = useState('');

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    setState('sending');
    setError('');
    try {
      const answer = await api.requestLink(email);
      setDevLink(answer.devLink ?? '');
      setState('sent');
    } catch (err) {
      setError(
        err instanceof ApiError ? err.message : 'The link could not be sent.',
      );
      setState('idle');
    }
  };

  return (
    <main className="page page-login">
      <div className="moon" aria-hidden="true" />
      <h1 className="brand">Bedtime</h1>
      <p className="lede">
        Tell a bedtime story aloud. The pictures appear as you speak.
      </p>
      {state === 'sent' ? (
        <div className="card">
          <p>
            A sign-in link is on its way to <strong>{email}</strong>. It works
            one time, for 15 minutes.
          </p>
          {devLink && (
            <button
              type="button"
              className="button"
              onClick={() => {
                window.location.hash = devLink.split('#')[1];
                onDevLink();
              }}
            >
              Development: use the link now
            </button>
          )}
        </div>
      ) : (
        <form className="card" onSubmit={submit}>
          <label htmlFor="email">Your email address</label>
          <input
            id="email"
            type="email"
            autoComplete="email"
            inputMode="email"
            required
            value={email}
            onChange={(event) => setEmail(event.target.value)}
            placeholder="you@example.com"
          />
          <button
            type="submit"
            className="button"
            disabled={state === 'sending'}
          >
            {state === 'sending' ? 'Sending…' : 'Send me a sign-in link'}
          </button>
          <p className="small">
            No password. New accounts get free pictures to try a story.
          </p>
        </form>
      )}
      {error && <p className="notice notice-error">{error}</p>}
    </main>
  );
};

export { Login };
