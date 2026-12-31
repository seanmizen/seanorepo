import { type FormEvent, useState } from 'react';
import { deleteVault, type Habit } from './api';
import { canUsePasskeys } from './passkey';
import { go, Link, stateText } from './route';
import { makePrivate, saveOrder } from './sealed';
import { useHabits } from './useHabits';
import { hasPasskey, hasRecovery, type OpenVault, useVault } from './useVault';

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
}: {
  label: string;
  button: string;
  disabled: boolean;
  onCode: (code: string) => void;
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
  only = false,
  onDone,
}: {
  prepared: Prepared;
  /** There is no passkey. */
  only?: boolean;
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
      {only && (
        <p className="hint">
          <b>
            This code is the only key. If you lose it, nobody can get your
            private habits back.
          </b>
        </p>
      )}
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
 * The user has only a passkey: says what can go wrong, and offers a recovery
 * code (REQ-HABITS-026).
 */
const BackupOffer = ({
  skip,
  onSaved,
}: {
  skip: { label: string; onClick: () => void } | null;
  onSaved: () => void;
}) => {
  const vault = useVault();
  const { busy, run, alert } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  if (prepared) return <SaveCode prepared={prepared} onDone={onSaved} />;
  return (
    <>
      <div className="section-label">NO RECOVERY CODE</div>
      <div className="group warning">
        <b>If you lose your passkey, you lose your private habits for good.</b>
        <p className="small">
          {vault.backup && !vault.backup.synced
            ? 'This passkey stays on this device. If you lose or reset the device, the passkey is gone. '
            : 'Your phone can copy the passkey to your next phone, but usually not from iPhone to Android, or back. '}
          We cannot get them back for you. A recovery code will always allow you
          to recover your activities. Save it!
        </p>
      </div>
      {alert}
      <button
        type="button"
        className="btn"
        disabled={busy}
        onClick={() => run(async () => setPrepared(await vault.prepareCode()))}
      >
        Save a recovery code
      </button>
      {skip && (
        <button
          type="button"
          className="link center-link"
          onClick={skip.onClick}
        >
          {skip.label}
        </button>
      )}
    </>
  );
};

/**
 * Sets up or unlocks the private habits (REQ-HABITS-024). The form of a habit
 * has it too. `onOpen` runs one time, after the user opened them here.
 */
export const VaultGate = ({
  onOpen,
}: {
  onOpen?: (v: OpenVault) => Promise<unknown>;
}) => {
  const vault = useVault();
  const { busy, run, alert, nextTap } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const { state } = vault;
  if (state.status === 'open') return null;
  const canPasskey = canUsePasskeys();
  const opened = (work: () => Promise<OpenVault>) =>
    run(async () => {
      const v = await work();
      await onOpen?.(v);
    });
  if (state.status === 'locked')
    return (
      <>
        <p className="muted hint">
          Your private habits are locked on this device.
        </p>
        {alert}
        {hasPasskey(state.vault) && canPasskey && (
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() => opened(vault.unlockWithPasskey)}
          >
            Unlock with your passkey
          </button>
        )}
        {hasRecovery(state.vault) ? (
          <CodeInput
            label="Recovery code"
            button="Unlock with the code"
            disabled={busy}
            onCode={(code) => opened(() => vault.unlockWithCode(code))}
          />
        ) : (
          <p className="footnote">
            Is the passkey not on this device? Open Private habits on a device
            that shows them, and save a recovery code there. Then come back.
          </p>
        )}
      </>
    );
  if (prepared)
    return (
      <SaveCode
        only
        prepared={{
          code: prepared.code,
          finish: async () => {
            await opened(() => prepared.finish() as Promise<OpenVault>);
          },
        }}
      />
    );
  return (
    <>
      <p className="muted hint">
        Private habits are encrypted on your phone before they are saved. The
        people who run the Habits app cannot read them in the database.
      </p>
      {alert}
      {canPasskey && (
        <>
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() => opened(() => vault.setUpWithPasskey(nextTap))}
          >
            Lock them with a passkey
          </button>
          <p className="footnote">
            Your phone keeps the passkey. You open it with your face, your
            finger or the code of your phone.
          </p>
        </>
      )}
      <button
        type="button"
        className={canPasskey ? 'link center-link' : 'btn'}
        disabled={busy}
        onClick={() =>
          run(async () => setPrepared(await vault.setUpWithCode()))
        }
      >
        {canPasskey ? 'Use a recovery code instead' : 'Use a recovery code'}
      </button>
    </>
  );
};

/** In the form of a habit, just after the setup with a passkey. */
export const NewVaultNote = () => {
  const vault = useVault();
  if (vault.state.status !== 'open' || !vault.backup) return null;
  return (
    <BackupOffer
      skip={{ label: 'Not now', onClick: vault.dropBackup }}
      onSaved={() => undefined}
    />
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

  /** Each private habit that is plain text, and the one of the lock (/log/edit). */
  const encrypt = (v: OpenVault, asked: string) =>
    run(async () => {
      const list = habits.filter(
        (h) => h.sealed === null && (h.private || h.slug === asked),
      );
      if (list.length === 0) return;
      if (!(await flush()))
        throw new Error('A change is not saved yet. Try again soon.');
      const done: string[] = [];
      try {
        let next = order;
        for (const h of list) {
          const slug = await makePrivate(v, h, inputOf(h));
          next = next.map((x) => (x === h.slug ? slug : x));
          await saveOrder(v, next).catch(() => undefined);
          done.push(h.name);
        }
      } finally {
        // Each habit is one step, so the ones before an error are done.
        await refresh();
        if (done.length > 0)
          setNote(
            `${done.join(', ')} ${done.length === 1 ? 'is' : 'are'} private and encrypted. Followers cannot see ${done.length === 1 ? 'it' : 'them'}.`,
          );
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
      <VaultGate onOpen={(v) => encrypt(v, stateText('lock'))} />
      {state.status === 'none' && plain.length > 0 && (
        <p className="footnote">
          This also encrypts the habits that are private now:{' '}
          {plain.map((h) => h.name).join(', ')}.
        </p>
      )}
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
                onClick={() => encrypt(state, '')}
              >
                {busy ? 'Encrypting…' : 'Encrypt them now'}
              </button>
              <p className="footnote">
                This also deletes their old unencrypted copies from the
                database.
              </p>
            </>
          )}
          {!hasRecovery(state.vault) && !busy && (
            <BackupOffer
              skip={
                vault.backup && {
                  label: 'Not now',
                  onClick: () => {
                    vault.dropBackup();
                    go('/log/edit');
                  },
                }
              }
              onSaved={() => setNote('The recovery code is saved.')}
            />
          )}
          <Link className="link" href="/log/edit">
            Choose what is private
          </Link>
          {hasRecovery(state.vault) &&
            hasPasskey(state.vault) &&
            canUsePasskeys() && (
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
          {hasRecovery(state.vault) && canUsePasskeys() && (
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
            {hasRecovery(state.vault)
              ? 'No passkey and no code?'
              : 'Is the passkey gone, and no device shows them?'}{' '}
            Then nobody can open {locked === 1 ? 'this habit' : 'these habits'}.
            You can only delete them and start again.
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
