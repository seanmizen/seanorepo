import { type FormEvent, type ReactNode, useState } from 'react';
import { deleteVault, type Habit } from './api';
import { canUsePasskeys } from './passkey';
import { Link } from './route';
import { makePrivate, saveOrder } from './sealed';
import { useHabits } from './useHabits';
import { hasPasskey, useVault } from './useVault';

/** Runs one step at a time, and shows its error. */
const useStep = () => {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [tap, setTap] = useState<(() => void) | null>(null);
  /** Shows a button, and waits for a tap on it. */
  const nextTap = () =>
    new Promise<void>((done) => {
      setTap(() => () => {
        setTap(null);
        done();
      });
    });
  const run = async (work: () => Promise<unknown>) => {
    setBusy(true);
    setError('');
    try {
      await work();
      return true;
    } catch (e) {
      setError(e instanceof Error ? e.message : 'That did not work.');
      return false;
    } finally {
      setBusy(false);
    }
  };
  const alert = (
    <>
      {error && (
        <p className="error small hint" role="alert">
          {error}
        </p>
      )}
      {tap && (
        <>
          <p className="muted hint">
            The passkey is made. Use it one time to finish.
          </p>
          <button type="button" className="btn" onClick={tap}>
            Use the passkey
          </button>
        </>
      )}
    </>
  );
  return { busy, run, alert, nextTap };
};

const CodeInput = ({
  label,
  button,
  disabled,
  onCode,
  children,
}: {
  label: string;
  button: string;
  disabled: boolean;
  onCode: (code: string) => void;
  children?: ReactNode;
}) => {
  const [code, setCode] = useState('');
  return (
    <form
      onSubmit={(e: FormEvent) => {
        e.preventDefault();
        onCode(code);
      }}
    >
      <div className="group form">
        <input
          className="text"
          aria-label={label}
          placeholder={label}
          autoComplete="off"
          autoCapitalize="characters"
          spellCheck={false}
          value={code}
          onChange={(e) => setCode(e.target.value)}
        />
      </div>
      {children}
      <button
        type="submit"
        className="btn light"
        disabled={disabled || code.trim() === ''}
      >
        {button}
      </button>
    </form>
  );
};

type Prepared = { code: string; finish: () => Promise<unknown> };

/** Shows a recovery code. The user must type a part of it to go on. */
const SaveCode = ({
  prepared,
  onDone,
}: {
  prepared: Prepared;
  onDone?: () => void;
}) => {
  const { busy, run, alert } = useStep();
  const [copied, setCopied] = useState(false);
  const last = prepared.code.slice(-4);
  return (
    <>
      <div className="section-label">YOUR RECOVERY CODE</div>
      <div className="group">
        <p className="recovery">{prepared.code}</p>
      </div>
      <p className="footnote">
        Write it down, or keep it in your password manager. It opens your
        private habits on a new phone. We do not have a copy.{' '}
        <button
          type="button"
          className="text-link"
          onClick={() =>
            navigator.clipboard.writeText(prepared.code).then(
              () => setCopied(true),
              () => undefined,
            )
          }
        >
          {copied ? 'Copied' : 'Copy it'}
        </button>
      </p>
      {alert}
      <CodeInput
        label="Type the last 4 characters"
        button="I have saved it"
        disabled={busy}
        onCode={(text) =>
          run(async () => {
            if (text.trim().toUpperCase() !== last)
              throw new Error('Those are not the last 4 characters.');
            await prepared.finish();
            onDone?.();
          })
        }
      />
    </>
  );
};

/**
 * Sets up or unlocks the private habits (REQ-HABITS-024). It shows nothing
 * when they are open. The form of a habit has it too.
 */
export const VaultGate = () => {
  const vault = useVault();
  const { busy, run, alert, nextTap } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const { state } = vault;
  if (state.status === 'open') return null;
  if (state.status === 'locked')
    return (
      <>
        <p className="muted hint">
          Your private habits are locked on this device.
        </p>
        {alert}
        {hasPasskey(state.vault) && canUsePasskeys() && (
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() => run(vault.unlockWithPasskey)}
          >
            Unlock with your passkey
          </button>
        )}
        <CodeInput
          label="Recovery code"
          button="Unlock with the code"
          disabled={busy}
          onCode={(code) => run(() => vault.unlockWithCode(code))}
        />
      </>
    );
  if (prepared) return <SaveCode prepared={prepared} />;
  const start = (withPasskey: boolean) =>
    run(async () => setPrepared(await vault.prepare(withPasskey, nextTap)));
  return (
    <>
      <p className="muted hint">
        Private habits are encrypted on your phone before they are saved. The
        people who run the Habits app cannot read them in the database.
      </p>
      <p className="hint">
        <b>
          If you lose your passkey and your recovery code, nobody can get your
          private habits back.
        </b>
      </p>
      {alert}
      {canUsePasskeys() && (
        <button
          type="button"
          className="btn"
          disabled={busy}
          onClick={() => start(true)}
        >
          Set up with a passkey
        </button>
      )}
      <button
        type="button"
        className="btn light"
        disabled={busy}
        onClick={() => start(false)}
      >
        Use only a recovery code
      </button>
    </>
  );
};

/** The note on the log, the calendar and the edit page. */
export const LockedNote = () => {
  const { habits, locked } = useHabits();
  const plain = habits.filter((h) => h.private && h.sealed === null).length;
  if (locked > 0)
    return (
      <p className="hint small locked-note">
        {locked === 1
          ? '1 private habit is locked.'
          : `${locked} private habits are locked.`}{' '}
        <Link className="text-link" href="/private">
          Unlock
        </Link>
      </p>
    );
  if (plain > 0)
    return (
      <p className="hint small locked-note">
        Your private habits are hidden, but not encrypted yet.{' '}
        <Link className="text-link" href="/private">
          Encrypt them
        </Link>
      </p>
    );
  return null;
};

const inputOf = (h: Habit) => ({
  name: h.name,
  spec: h.spec,
  role: h.role,
  private: true,
  share: false,
});

/** /private */
export const PrivatePage = () => {
  const vault = useVault();
  const { habits, order, locked, refresh, flush } = useHabits();
  const { busy, run, alert, nextTap } = useStep();
  const [note, setNote] = useState('');
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const { state } = vault;
  const sealed = habits.filter((h) => h.sealed !== null);
  const plain = habits.filter((h) => h.private && h.sealed === null);

  const encryptAll = () =>
    run(async () => {
      if (state.status !== 'open') return;
      if (!(await flush()))
        throw new Error('A change is not saved yet. Try again soon.');
      try {
        let next = order;
        for (const h of plain) {
          const slug = await makePrivate(state, h, inputOf(h));
          next = next.map((x) => (x === h.slug ? slug : x));
          await saveOrder(state, next).catch(() => undefined);
        }
      } finally {
        // Each habit is one step, so the ones before an error are done.
        await refresh();
      }
    });

  const startAgain = () => {
    if (
      !window.confirm(
        'Delete all your encrypted private habits and their entries? This cannot be undone.',
      )
    )
      return;
    run(async () => {
      if (state.status !== 'locked') return;
      await deleteVault(state.vault.id).finally(vault.refresh);
      await refresh();
    });
  };

  return (
    <main className="page">
      <Link className="link back" href="/log/edit">
        ‹ Edit habits
      </Link>
      <header className="head">
        <h1>Private habits</h1>
      </header>
      <VaultGate />
      {note && <output className="hint small">{note}</output>}
      {alert}
      {state.status === 'open' && !prepared && (
        <>
          <p className="hint">
            {sealed.length === 0
              ? 'Private habits are ready to use.'
              : sealed.length === 1
                ? '1 private habit is encrypted.'
                : `${sealed.length} private habits are encrypted.`}
          </p>
          {plain.length > 0 && (
            <>
              <p className="muted hint">
                Not encrypted yet: {plain.map((h) => h.name).join(', ')}.
              </p>
              <button
                type="button"
                className="btn"
                disabled={busy}
                onClick={encryptAll}
              >
                {busy ? 'Encrypting…' : 'Encrypt them now'}
              </button>
              <p className="footnote">
                This also deletes their old unencrypted copies from the
                database.
              </p>
            </>
          )}
          <Link className="link" href="/log/edit">
            Choose what is private
          </Link>
          {hasPasskey(state.vault) && canUsePasskeys() && (
            <button
              type="button"
              className="link"
              disabled={busy}
              onClick={() =>
                run(async () => setPrepared(await vault.prepareCode()))
              }
            >
              Make a new recovery code
            </button>
          )}
          {canUsePasskeys() && (
            <>
              <div className="section-label">ADD A PASSKEY</div>
              <CodeInput
                label="Recovery code"
                button="Add a passkey"
                disabled={busy}
                onCode={(code) =>
                  run(async () => {
                    await vault.addPasskey(code, nextTap);
                    setNote('The passkey is added.');
                  })
                }
              />
            </>
          )}
        </>
      )}
      {prepared && (
        <SaveCode
          prepared={prepared}
          onDone={() => {
            setPrepared(null);
            setNote('The new recovery code works now. The old one does not.');
          }}
        />
      )}
      {state.status === 'locked' && (
        <>
          <p className="footnote">
            No passkey and no code? Then nobody can open{' '}
            {locked === 1 ? 'this habit' : 'these habits'}. You can only delete
            them and start again.
          </p>
          <button
            type="button"
            className="link danger-link"
            disabled={busy}
            onClick={startAgain}
          >
            Delete them and start again
          </button>
        </>
      )}
    </main>
  );
};
