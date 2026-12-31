import { type FormEvent, useState } from 'react';
import { isSealedSlug } from '../habits-be/src/habit';
import { deleteVault, type Habit } from './api';
import { canUsePasskeys } from './passkey';
import { go, Link, stateText, userPath } from './route';
import { lockError, makeOpen, makePrivate, saveOrder } from './sealed';
import { deviceName, toast } from './toast';
import { LeaveSheet, useUnsaved } from './unsaved';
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
        <p className="error small hint center" role="alert">
          {error}
        </p>
      )}
      {tap && (
        <>
          <p className="hint center">Passkey created. Use it once to finish.</p>
          <button type="button" className="btn" onClick={tap}>
            Use my passkey
          </button>
        </>
      )}
    </>
  );
  return { busy, run, alert, nextTap, waiting: tap !== null };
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

/** Shows a recovery code, and ways to keep it. */
const SaveCode = ({
  prepared,
  only = false,
  onDone,
}: {
  prepared: Prepared;
  /** There is no passkey, so a bad copy of the code has no second chance. */
  only?: boolean;
  onDone?: () => void;
}) => {
  const { busy, run, alert } = useStep();
  const { code } = prepared;
  // The code works only after finish().
  const { leave, stay, release } = useUnsaved(true, '/private');
  const copy = () =>
    navigator.clipboard.writeText(code).then(
      () => toast('Copied to clipboard'),
      () => toast('Not copied. Press and hold the code.'),
    );
  /** The share menu of the phone. The code does not go to the server. */
  const send = () =>
    navigator
      .share({ text: `My Habits recovery code: ${code}` })
      .catch((e) => (e?.name === 'AbortError' ? undefined : copy()));
  const finish = () =>
    run(async () => {
      await prepared.finish();
      release();
      onDone?.();
    });
  return (
    <>
      <h2 className="center">Your recovery code</h2>
      <p className="hint center">
        Save it somewhere other than this {deviceName()}.{' '}
        {only && 'If you lose it, you lose your private habits for good. '}We
        can’t recover it for you.
      </p>
      <div className="group">
        <p className="recovery">{code}</p>
      </div>
      {typeof navigator.share === 'function' && (
        <button type="button" className="btn" onClick={send}>
          Send it to myself
        </button>
      )}
      <button type="button" className="btn light" onClick={copy}>
        Copy to clipboard
      </button>
      {alert}
      {only ? (
        <CodeInput
          label="Type the last 4 characters"
          button="I’ve saved it"
          disabled={busy}
          onCode={(text) =>
            text.trim().toUpperCase() === code.slice(-4)
              ? finish()
              : run(async () => {
                  throw new Error('Those aren’t the last 4 characters.');
                })
          }
        />
      ) : (
        <button
          type="button"
          className="link center-link"
          disabled={busy}
          onClick={finish}
        >
          I’ve saved it
        </button>
      )}
      {leave && (
        <LeaveSheet
          title="This code doesn’t work yet"
          text="It starts to work when you tap “I’ve saved it”. If you leave now, don’t keep this code."
          leaveText="Leave without this code"
          onLeave={leave}
          onStay={stay}
        />
      )}
    </>
  );
};

/**
 * The user has only a passkey: says what can go wrong, and offers a recovery
 * code (REQ-HABITS-026).
 */
const BackupOffer = ({ onSkip }: { onSkip: (() => void) | null }) => {
  const vault = useVault();
  const { habits } = useHabits();
  const { busy, run, alert } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const count = habits.filter((h) => h.sealed !== null).length;
  if (prepared)
    return (
      <SaveCode
        prepared={prepared}
        onDone={() => toast('Recovery code created.')}
      />
    );
  return (
    <>
      <h2 className="center">You don’t have a recovery code</h2>
      <p className="hint center">
        {count === 0
          ? 'Private habits are encrypted.'
          : count === 1
            ? 'Your private habit is encrypted.'
            : `Your ${count} private habits are encrypted.`}{' '}
        If you lose your passkey, {count === 1 ? 'it’s' : 'they’re'} gone for
        good.
      </p>
      <p className="hint center">
        A recovery code will always allow you to recover your activities. Save
        it!
      </p>
      {alert}
      <button
        type="button"
        className="btn"
        disabled={busy}
        onClick={() => run(async () => setPrepared(await vault.prepareCode()))}
      >
        Get my recovery code
      </button>
      {onSkip && (
        <button type="button" className="link center-link" onClick={onSkip}>
          Not now
        </button>
      )}
      <p className="footnote center">
        {vault.backup && !vault.backup.synced
          ? 'This passkey only works on this device.'
          : 'Get a recovery code before you switch between iPhone and Android.'}
      </p>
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
  const { busy, run, alert, nextTap, waiting } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const [useCode, setUseCode] = useState(false);
  const { state } = vault;
  if (state.status === 'open') return null;
  const canPasskey = canUsePasskeys();
  const opened = (work: () => Promise<OpenVault>) =>
    run(async () => {
      const v = await work();
      await onOpen?.(v);
    });
  if (state.status === 'locked') {
    const passkey = hasPasskey(state.vault) && canPasskey;
    const code = hasRecovery(state.vault);
    return (
      <>
        <h2 className="center">Unlock your private habits</h2>
        {!useCode && alert}
        {passkey && (
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() => opened(vault.unlockWithPasskey)}
          >
            Use my passkey
          </button>
        )}
        {!code ? (
          <p className="footnote center">
            No passkey here? Get a recovery code from a phone that’s already
            unlocked.
          </p>
        ) : useCode || !passkey ? (
          <>
            {useCode && alert}
            <CodeInput
              label="Recovery code"
              button="Unlock"
              disabled={busy}
              onCode={(text) => opened(() => vault.unlockWithCode(text))}
            />
          </>
        ) : (
          <button
            type="button"
            className="btn light"
            onClick={() => setUseCode(true)}
          >
            Use my recovery code
          </button>
        )}
      </>
    );
  }
  // One thing to do, and one button.
  if (waiting) return alert;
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
      <p className="hint center">
        Private habits are encrypted, so the people who run the Habits app can’t
        read them.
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
            Create a passkey
          </button>
          <p className="footnote center">
            It’s saved in your {deviceName()}’s password manager. You use it the
            same way you unlock your {deviceName()}.
          </p>
          <p className="footnote center other-way">
            If you don’t want to save a passkey to your {deviceName()}, you can
            use the recovery code instead. You’ll have to keep it safe yourself
            though.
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
        Use a recovery code
      </button>
    </>
  );
};

/** In the form of a habit, just after the setup with a passkey. */
export const NewVaultNote = () => {
  const vault = useVault();
  if (vault.state.status !== 'open' || !vault.backup) return null;
  return <BackupOffer onSkip={vault.dropBackup} />;
};

// No text here has the name of a private habit (REQ-HABITS-029).
const countOf = (n: number) =>
  n === 1 ? '1 private habit' : `${n} private habits`;

const notYet = (habits: Habit[]) =>
  `${countOf(habits.length)} ${habits.length === 1 ? 'isn’t' : 'aren’t'} encrypted yet`;

/** The note on the log, the calendar and the edit page. */
export const LockedNote = () => {
  const { habits, locked } = useHabits();
  const plain = habits.filter((h) => h.private && h.sealed === null);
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
  if (plain.length > 0)
    return (
      <p className="hint small locked-note">
        {notYet(plain)}.{' '}
        <Link className="text-link" href="/private">
          {plain.length === 1 ? 'Encrypt it' : 'Encrypt them'}
        </Link>
      </p>
    );
  return null;
};

const Badge = ({ calm }: { calm: boolean }) => (
  <div className={calm ? 'lock-badge calm' : 'lock-badge'}>
    <svg width="42" height="42" viewBox="0 0 24 24" aria-hidden="true">
      <path
        d="M7 11h10a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-6a2 2 0 0 1 2-2zM8 11V7a4 4 0 0 1 8 0v4"
        fill="none"
        stroke="currentColor"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  </div>
);

const Tick = () => (
  <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true">
    <path
      d="M4 12.5l5.5 5.5L20 6.5"
      fill="none"
      stroke="currentColor"
      strokeWidth="3"
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
);

/** One key of the vault, and whether the user has it. */
const KeyRow = ({
  name,
  has,
  yes,
}: {
  name: string;
  has: boolean;
  yes: string;
}) => (
  <div className="row static">
    <span className="grow">{name}</span>
    <span className={has ? 'key-state on' : 'key-state'}>
      {has && <Tick />}
      {has ? yes : 'None'}
    </span>
  </div>
);

/** After the recovery code opened the habits on this device. */
const PasskeyOffer = () => {
  const vault = useVault();
  const { busy, run, alert, nextTap, waiting } = useStep();
  if (waiting) return alert;
  return (
    <>
      <h2 className="center">Create a passkey on this {deviceName()}?</h2>
      <p className="hint center">You won’t need the code here again.</p>
      {alert}
      <button
        type="button"
        className="btn"
        disabled={busy}
        onClick={() =>
          run(async () => {
            await vault.addPasskey(nextTap);
            toast('Passkey created.');
          })
        }
      >
        Create passkey
      </button>
      <button
        type="button"
        className="link center-link"
        onClick={vault.dropPasskeyOffer}
      >
        Not now
      </button>
    </>
  );
};

/** For a user with only a recovery code, who wants a passkey after all. */
const AddPasskey = () => {
  const vault = useVault();
  const { busy, run, alert, nextTap, waiting } = useStep();
  const [asked, setAsked] = useState(false);
  if (waiting) return alert;
  if (!asked)
    return (
      <button
        type="button"
        className="link center-link"
        onClick={() => setAsked(true)}
      >
        Add a passkey
      </button>
    );
  return (
    <>
      <p className="hint center add-passkey">
        Enter your recovery code once. After that, your passkey unlocks your
        habits.
      </p>
      {alert}
      <CodeInput
        label="Recovery code"
        button="Create passkey"
        disabled={busy}
        onCode={(code) =>
          run(async () => {
            await vault.addPasskey(nextTap, code);
            toast('Passkey created.');
          })
        }
      />
    </>
  );
};

/** /private/code: a new recovery code, for a user who lost the old one. */
export const CodePage = () => {
  const vault = useVault();
  const { busy, run, alert } = useStep();
  const [prepared, setPrepared] = useState<Prepared | null>(null);
  const [done, setDone] = useState(false);
  const { state } = vault;
  // There is no code to replace here.
  if (state.status !== 'open' || !hasRecovery(state.vault))
    return <PrivatePage />;
  return (
    <main className="page">
      <Link className="link back" href="/private">
        ‹ Private habits
      </Link>
      <header className="head">
        <h1>Recovery code</h1>
      </header>
      {prepared ? (
        <SaveCode
          prepared={prepared}
          onDone={() => {
            setPrepared(null);
            setDone(true);
          }}
        />
      ) : done ? (
        <output className="hint center">
          Your new recovery code is ready. The old one no longer works.
        </output>
      ) : !hasPasskey(state.vault) ? (
        <p className="hint center">
          You don’t have a passkey, so we can’t replace your recovery code.
        </p>
      ) : !canUsePasskeys() ? (
        <p className="hint center">
          Open this page on a device with your passkey.
        </p>
      ) : (
        <>
          <p className="hint center">
            Your passkey still works. Get a new code to replace the old one.
          </p>
          {alert}
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() =>
              run(async () => setPrepared(await vault.prepareCode()))
            }
          >
            Get a new code
          </button>
        </>
      )}
    </main>
  );
};

const inputOf = (h: Habit, isPrivate = true) => ({
  name: h.name,
  spec: h.spec,
  role: h.role,
  private: isPrivate,
  share: false,
});

/** What the user discarded, for the text after it. */
type Discarded = { passkey: boolean; code: boolean; asked: boolean };

const keysText = (passkey: boolean, code: boolean) =>
  passkey && code
    ? 'passkey and recovery code'
    : passkey
      ? 'passkey'
      : 'recovery code';

/**
 * Discards the passkey and the recovery code together (REQ-HABITS-028). First
 * each private habit opens, because nobody can read it after that.
 */
const DiscardKeys = ({ onDone }: { onDone: (d: Discarded) => void }) => {
  const vault = useVault();
  const { habits, order, refresh, flush } = useHabits();
  const { busy, run, alert } = useStep();
  const [asking, setAsking] = useState(false);
  const { state } = vault;
  if (state.status !== 'open') return null;
  const sealed = habits.filter((h) => h.sealed !== null);
  const passkey = hasPasskey(state.vault);
  const code = hasRecovery(state.vault);
  const words = keysText(passkey, code);

  const discard = () =>
    run(async () => {
      const shown: Habit[] = [];
      try {
        if (order.filter(isSealedSlug).length > sealed.length)
          throw new Error(
            `Nothing was discarded. One of your private habits can’t be read, and it needs your ${words}.`,
          );
        if (!(await flush()))
          throw new Error('Your last change isn’t saved yet. Try again.');
        let next = order;
        for (const h of sealed) {
          const slug = await makeOpen(state, h, inputOf(h, false)).catch(
            (e) => {
              throw lockError('One habit', false, e);
            },
          );
          shown.push(h);
          next = next.map((x) => (x === h.slug ? slug : x));
          await saveOrder(state, next).catch(() => undefined);
        }
        const asked = await vault.discard();
        onDone({ passkey, code, asked });
      } finally {
        // Each habit is one step, so the ones before an error are open.
        await refresh();
        setAsking(false);
        if (shown.length > 0)
          toast(
            `Your followers can now see ${shown.length} more ${shown.length === 1 ? 'habit' : 'habits'}.`,
          );
      }
    });

  return (
    <>
      {alert}
      <button
        type="button"
        className="link center-link danger-link"
        onClick={() => setAsking(true)}
      >
        Discard my {words}
      </button>
      {asking && (
        <div className="dim">
          <div
            className="sheet"
            role="dialog"
            aria-modal="true"
            aria-labelledby="discard-title"
          >
            <h2 id="discard-title">Discard your {words}?</h2>
            {sealed.length > 0 && (
              <p>
                {countOf(sealed.length)} won’t be private any more. Your
                followers will see {sealed.length === 1 ? 'it' : 'them'},
                including old entries.
              </p>
            )}
            <p className="muted small">
              To make a habit private again, you’ll need to create a new passkey
              or recovery code.
            </p>
            <button
              type="button"
              className="btn danger"
              disabled={busy}
              onClick={discard}
            >
              {busy
                ? 'Discarding…'
                : sealed.length > 0
                  ? 'Discard and show my habits'
                  : 'Discard'}
            </button>
            <button
              type="button"
              className="link center-link"
              disabled={busy}
              onClick={() => setAsking(false)}
            >
              Cancel
            </button>
          </div>
        </div>
      )}
    </>
  );
};

/** /private */
export const PrivatePage = () => {
  const vault = useVault();
  const { habits, order, refresh, flush } = useHabits();
  const { busy, run, alert } = useStep();
  const { state } = vault;
  const [discarded, setDiscarded] = useState<Discarded | null>(null);
  const sealed = habits.filter((h) => h.sealed !== null);
  const plain = habits.filter((h) => h.private && h.sealed === null);

  /** Each private habit that is plain text, and the one of the lock (/log/edit). */
  const encrypt = (v: OpenVault, asked: string) =>
    run(async () => {
      const list = habits.filter(
        (h) => h.sealed === null && (h.private || h.slug === asked),
      );
      if (list.length === 0) return;
      const done: Habit[] = [];
      try {
        if (!(await flush())) throw new Error('A change is not saved yet.');
        let next = order;
        for (const h of list) {
          const slug = await makePrivate(v, h, inputOf(h));
          next = next.map((x) => (x === h.slug ? slug : x));
          await saveOrder(v, next).catch(() => undefined);
          done.push(h);
        }
      } catch (e) {
        throw lockError('One habit', true, e);
      } finally {
        // Each habit is one step, so the ones before an error are done.
        await refresh();
        if (done.length > 0)
          toast(
            done.length === 1
              ? 'Your habit is private. Only you can read it.'
              : `Your ${done.length} habits are private. Only you can read them.`,
          );
      }
    });

  const startAgain = () => {
    if (
      !window.confirm(
        'Delete your private habits and all their entries? This can’t be undone.',
      )
    )
      return;
    run(async () => {
      if (state.status !== 'locked') return;
      await deleteVault(state.vault.id).finally(vault.refresh);
      await refresh();
    });
  };

  if (discarded && state.status === 'none')
    return (
      <main className="page">
        <header className="head">
          <h1>Private habits</h1>
        </header>
        <h2 className="center discarded">
          Your {keysText(discarded.passkey, discarded.code)}{' '}
          {discarded.passkey && discarded.code ? 'are' : 'is'} discarded
        </h2>
        {discarded.passkey && (
          <p className="hint center">
            {discarded.asked
              ? `We asked your ${deviceName()} to delete the passkey, but we can’t check that it did. If it’s still in your password manager, delete it there.`
              : `Your passkey is still in your ${deviceName()}’s password manager. It doesn’t unlock anything now, so you can delete it there.`}
          </p>
        )}
        <Link className="link center-link" href={userPath(vault.username)}>
          Done
        </Link>
      </main>
    );

  return (
    <main className="page">
      {stateText('lock') ? (
        <Link className="link back" href="/log/edit">
          ‹ Edit habits
        </Link>
      ) : (
        <Link className="link back" href={userPath(vault.username)}>
          ‹ Profile
        </Link>
      )}
      <header className="head">
        <h1>Private habits</h1>
      </header>
      <Badge
        calm={
          state.status === 'open' &&
          plain.length === 0 &&
          hasRecovery(state.vault)
        }
      />
      <VaultGate onOpen={(v) => encrypt(v, stateText('lock'))} />
      {alert}
      {state.status === 'none' && plain.length > 0 && (
        <p className="footnote center">
          This also encrypts your{' '}
          {plain.length === 1 ? 'private habit' : countOf(plain.length)}.
        </p>
      )}
      {state.status === 'open' && plain.length > 0 && (
        <>
          <h2 className="center">{notYet(plain)}</h2>
          <button
            type="button"
            className="btn"
            disabled={busy}
            onClick={() => encrypt(state, '')}
          >
            {busy
              ? 'Encrypting…'
              : plain.length === 1
                ? 'Encrypt it'
                : 'Encrypt them'}
          </button>
        </>
      )}
      {state.status === 'open' &&
        !busy &&
        (!hasRecovery(state.vault) ? (
          <BackupOffer
            onSkip={
              vault.backup &&
              (() => {
                vault.dropBackup();
                go('/log/edit');
              })
            }
          />
        ) : vault.offerPasskey ? (
          <PasskeyOffer />
        ) : plain.length > 0 ? null : (
          <>
            {sealed.length > 0 ? (
              <>
                <h2 className="center">
                  {sealed.length === 1
                    ? 'Your private habit is encrypted'
                    : `Your ${sealed.length} private habits are encrypted`}
                </h2>
                <p className="hint center">
                  {hasPasskey(state.vault)
                    ? `Unlock ${sealed.length === 1 ? 'it' : 'them'} with the passkey saved in your ${deviceName()}’s password manager. Alternatively, use the recovery code you created.`
                    : `Unlock ${sealed.length === 1 ? 'it' : 'them'} with your recovery code. If you lose it, you lose your private habits for good.`}
                </p>
              </>
            ) : (
              <>
                <h2 className="center">No private habits yet</h2>
                <p className="hint center">
                  Tap a habit’s lock to make it private.
                </p>
                <Link className="link center-link" href="/log/edit">
                  Choose a habit
                </Link>
              </>
            )}
            <div className="group keys">
              <KeyRow name="Passkey" has={hasPasskey(state.vault)} yes="On" />
              <KeyRow name="Recovery code" has yes="Created" />
            </div>
            {hasPasskey(state.vault) ? (
              <Link className="link center-link" href="/private/code">
                Lost your recovery code?
              </Link>
            ) : (
              canUsePasskeys() && <AddPasskey />
            )}
          </>
        ))}
      {state.status === 'open' &&
        plain.length === 0 &&
        !vault.backup &&
        !vault.offerPasskey && <DiscardKeys onDone={setDiscarded} />}
      {state.status === 'locked' && (
        <>
          <p className="footnote center lost">
            You need your passkey or recovery code to unlock these habits. We
            can’t do it for you.
          </p>
          <button
            type="button"
            className="link center-link danger-link"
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
