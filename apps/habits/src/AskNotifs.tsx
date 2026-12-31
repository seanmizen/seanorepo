import { useEffect, useState } from 'react';
import { Switch } from './habits';
import {
  canPush,
  isBlocked,
  isOn,
  notNow,
  type Place,
  shouldAsk,
  turnOff,
  turnOn,
} from './push';
import { deviceName, toast } from './toast';

const RESULT = {
  on: 'Notifications are on.',
  blocked: `Notifications are blocked. You can allow them in the settings of your ${deviceName()}.`,
  closed: '',
  failed: 'Could not turn on notifications. Try again.',
};

/** True when they are on now. */
const start = async () => {
  const result = await turnOn();
  if (RESULT[result]) toast(RESULT[result]);
  return result;
};

/**
 * Asks before the phone asks, because a "Don't Allow" there is hard to take
 * back (REQ-HABITS-032).
 */
export const AskNotifs = ({ place }: { place: Place }) => {
  const [show, setShow] = useState(false);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    shouldAsk(place).then(setShow, () => undefined);
  }, [place]);
  if (!show) return null;
  return (
    <section className="group ask">
      <b>Want a reminder if you forget to log?</b>
      <p className="muted small">
        We’ll also notify you when someone follows or bothers you.
      </p>
      <button
        type="button"
        className="btn"
        disabled={busy}
        onClick={async () => {
          setBusy(true);
          const result = await start();
          setBusy(false);
          setShow(result === 'closed' || result === 'failed');
        }}
      >
        Turn on notifications
      </button>
      <button
        type="button"
        className="link center-link"
        onClick={() => {
          notNow(place);
          setShow(false);
        }}
      >
        Not now
      </button>
    </section>
  );
};

const LABEL = 'Send me notifications';

/** The switch for this device in the settings (REQ-HABITS-031). */
export const NotifsSetting = () => {
  const [on, setOn] = useState<boolean | null>(null);
  const [blocked, setBlocked] = useState(isBlocked);
  useEffect(() => {
    isOn().then(setOn, () => setOn(false));
  }, []);
  // An iPhone has them only in the app on the home screen.
  const add = !canPush && deviceName() !== 'computer';
  if ((!canPush && !add) || on === null) return null;

  const change = async (v: boolean) => {
    if (v) {
      const result = await start();
      setBlocked(isBlocked());
      if (result === 'on') setOn(true);
      return;
    }
    await turnOff().then(
      () => setOn(false),
      () => toast('Could not turn off notifications. Try again.'),
    );
  };

  return (
    <div className="row static setting">
      <span className="grow">
        {LABEL}
        <span className="muted small sub">
          {add
            ? 'These work once Habits is on your home screen. Open the share menu of your browser, then tap Add to Home Screen.'
            : blocked
              ? `Blocked on this ${deviceName()}. Allow notifications for Habits in its settings first.`
              : `When this is on, this ${deviceName()} shows a notification for each reminder, bother and new follower. When it’s off, they still go to your notif tray. Your other devices keep their own setting.`}
        </span>
      </span>
      {!add && !blocked && <Switch on={on} label={LABEL} onChange={change} />}
    </div>
  );
};
