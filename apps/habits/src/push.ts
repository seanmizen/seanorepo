import { addDevice, getPushKey, removeDevice } from './api';

/**
 * Notifications on this device (REQ-HABITS-031, REQ-HABITS-032). On an iPhone
 * they work only in the app on the home screen, and `canPush` is false in
 * Safari.
 */

export const canPush =
  'serviceWorker' in navigator &&
  'PushManager' in window &&
  'Notification' in window;

const read = (key: string) => {
  try {
    return localStorage.getItem(key) ?? '';
  } catch {
    return '';
  }
};
const write = (key: string, value: string) => {
  try {
    localStorage.setItem(key, value);
  } catch {
    // This browser keeps nothing. The card shows again.
  }
};

/** The user turned them on here. The phone can lose the address by itself. */
const WANTED = 'notifs';
/** The places where the user said "Not now". */
const ASKED = 'notifs-asked';
export type Place = 'log' | 'tray';

export const notNow = (...places: Place[]) =>
  write(ASKED, [...new Set([...read(ASKED).split(','), ...places])].join(','));

const subscription = async () =>
  (await navigator.serviceWorker.getRegistration())?.pushManager
    .getSubscription()
    .then((s) => s ?? undefined);

export const isBlocked = () => canPush && Notification.permission === 'denied';

export const isOn = async () =>
  canPush &&
  Notification.permission === 'granted' &&
  read(WANTED) === 'on' &&
  (await subscription()) !== undefined;

/** Each place asks one time, and only where a "yes" can work. */
export const shouldAsk = async (place: Place) =>
  canPush &&
  !isBlocked() &&
  !read(ASKED).split(',').includes(place) &&
  !(await isOn());

const subscribe = async () => {
  await navigator.serviceWorker.register('/sw.js');
  const { pushManager } = await navigator.serviceWorker.ready;
  const { key } = await getPushKey();
  const options = { userVisibleOnly: true, applicationServerKey: key };
  const s = await pushManager.subscribe(options).catch(async () => {
    // An address for an old key of the server stops a new one.
    await (await pushManager.getSubscription())?.unsubscribe();
    return pushManager.subscribe(options);
  });
  await addDevice(s.toJSON());
};

/** Call it from a tap, with nothing before it: an iPhone refuses it otherwise. */
export const turnOn = async (): Promise<
  'on' | 'blocked' | 'closed' | 'failed'
> => {
  try {
    const answer = await Notification.requestPermission();
    if (answer === 'denied') return 'blocked';
    if (answer !== 'granted') return 'closed';
    await subscribe();
    write(WANTED, 'on');
    return 'on';
  } catch {
    return 'failed';
  }
};

/** The switch in the settings. The card does not ask again after it. */
export const turnOff = async () => {
  const s = await subscription();
  if (s) {
    await removeDevice(s.endpoint);
    await s.unsubscribe();
  }
  write(WANTED, '');
  notNow('log', 'tray');
};

/** At each start: the server gets the address again, or a new one. */
export const syncDevice = async () => {
  if (!canPush || read(WANTED) !== 'on') return;
  if (Notification.permission === 'granted')
    await subscribe().catch(() => undefined);
};

/** After sign-out. The server forgot the address with the session. */
export const forgetDevice = async () => {
  setBadge(0);
  if (!canPush) return;
  write(WANTED, '');
  await subscription()
    .then((s) => s?.unsubscribe())
    .catch(() => undefined);
};

/** The number on the app icon. */
export const setBadge = (n: number) => {
  if (!('setAppBadge' in navigator)) return;
  (n > 0 ? navigator.setAppBadge(n) : navigator.clearAppBadge()).catch(
    () => undefined,
  );
};
