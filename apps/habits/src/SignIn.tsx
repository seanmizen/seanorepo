import { type FormEvent, useState } from 'react';
import { ApiError, askCode, type Me, setProfile, verifyCode } from './api';
import { PrivacyLink } from './PrivacyPage';

const message = (e: unknown) =>
  e instanceof ApiError ? e.message : 'No connection. Try again.';

/** The address that has a code. It stays when the user reads the privacy policy. */
let waiting = '';

/**
 * Sign in with an emailed code, and no password (REQ-HABITS-006). The
 * home-screen app on an iPhone does not share cookies with Safari, so the
 * user types the code here. The link in the email is for a browser.
 */
export const SignIn = ({
  oldLink,
  onSignedIn,
}: {
  /** The visitor opened a sign-in link that did not work. */
  oldLink: boolean;
  onSignedIn: (me: Me) => void;
}) => {
  const [email, setEmail] = useState(waiting);
  const [code, setCode] = useState('');
  const [step, setStep] = useState<'email' | 'code'>(
    waiting ? 'code' : 'email',
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(
    oldLink
      ? 'That sign-in link has expired or has already been used. Get a new code.'
      : '',
  );
  const [devCode, setDevCode] = useState('');

  const send = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      const r = await askCode(email);
      setDevCode(r.devCode ?? '');
      setStep('code');
      waiting = email;
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  };

  const verify = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      onSignedIn((await verifyCode(email, code)).user);
      waiting = '';
    } catch (err) {
      setError(message(err));
      setBusy(false);
    }
  };

  return (
    <main className="page sign-in">
      <header className="center">
        <h1>Habits</h1>
        <p className="muted">
          {step === 'email'
            ? 'Sign in with your email. No password.'
            : `We emailed a 6-digit code to ${email}.`}
        </p>
      </header>
      {step === 'email' ? (
        <form onSubmit={send}>
          <label className="section-label" htmlFor="email">
            EMAIL
          </label>
          <div className="group">
            <input
              id="email"
              className="field"
              type="email"
              autoComplete="email"
              inputMode="email"
              placeholder="you@example.com"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              required
            />
          </div>
          <button type="submit" className="btn" disabled={busy || !email}>
            {busy ? 'Sending…' : 'Email me a code'}
          </button>
        </form>
      ) : (
        <form onSubmit={verify}>
          <label className="section-label" htmlFor="code">
            CODE
          </label>
          <div className="group">
            <input
              id="code"
              className="field code"
              autoComplete="one-time-code"
              inputMode="numeric"
              pattern="[0-9]{6}"
              maxLength={6}
              placeholder="123456"
              value={code}
              onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))}
              required
            />
          </div>
          {devCode && (
            <p className="muted small center">Local code: {devCode}</p>
          )}
          <button
            type="submit"
            className="btn"
            disabled={busy || code.length !== 6}
          >
            {busy ? 'Checking…' : 'Sign in'}
          </button>
          <button
            type="button"
            className="link center-link"
            onClick={() => {
              setStep('email');
              waiting = '';
              setCode('');
              setError('');
            }}
          >
            Use another email
          </button>
        </form>
      )}
      {error && <output className="error center small">{error}</output>}
      <p className="muted small center">
        You stay signed in on this device for a year, or until you sign out.
      </p>
      <PrivacyLink center />
    </main>
  );
};

/** After the first sign-in: pick the username of the link /users/<username>. */
export const PickName = ({
  me,
  onDone,
}: {
  me: Me;
  onDone: (me: Me) => void;
}) => {
  const [username, setUsername] = useState(
    me.email
      .split('@')[0]
      .toLowerCase()
      .replace(/[^a-z0-9_]/g, '')
      .slice(0, 20),
  );
  const [name, setName] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError('');
    try {
      onDone((await setProfile(username, name)).user);
    } catch (err) {
      setError(message(err));
      setBusy(false);
    }
  };

  return (
    <main className="page sign-in">
      <header className="center">
        <h1>Welcome</h1>
        <p className="muted">
          Friends can find you by your name or username. You can change this in
          your settings.
        </p>
      </header>
      <form onSubmit={save}>
        <div className="group">
          <label className="row static">
            <span className="grow">Username</span>
            <input
              className="inline"
              autoCapitalize="none"
              autoCorrect="off"
              value={username}
              onChange={(e) => setUsername(e.target.value.toLowerCase())}
              required
            />
          </label>
          <label className="row static">
            <span className="grow">Name</span>
            <input
              className="inline"
              placeholder="Optional"
              value={name}
              onChange={(e) => setName(e.target.value)}
              maxLength={40}
            />
          </label>
        </div>
        <p className="muted small hint">
          3 to 20 characters: a to z, 0 to 9 and _. Your link:
          habits.seanmizen.com/users/{username || '…'}
        </p>
        <button type="submit" className="btn" disabled={busy}>
          Continue
        </button>
      </form>
      {error && <output className="error center small">{error}</output>}
    </main>
  );
};
