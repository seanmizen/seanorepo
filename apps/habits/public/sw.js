/**
 * The notifications (REQ-HABITS-031). It keeps no files and answers no
 * requests of the page. The server writes the message in habits-be/src/push.ts.
 */

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

const windows = () =>
  self.clients.matchAll({ type: 'window', includeUncontrolled: true });

self.addEventListener('push', (e) => {
  let m = {};
  try {
    m = e.data.json();
  } catch {
    // A phone blocks an app that shows nothing for a message.
  }
  const badge =
    'setAppBadge' in self.navigator && Number.isInteger(m.unread)
      ? self.navigator.setAppBadge(m.unread).catch(() => undefined)
      : undefined;
  e.waitUntil(
    Promise.all([
      self.registration.showNotification(m.title || 'Habits', {
        body: m.body || '',
        icon: '/icon-192.png',
        data: { path: m.path || '/notifs' },
      }),
      badge,
      // An open page shows the new number on its tab.
      windows().then((all) => {
        for (const w of all) w.postMessage({ habits: 'new' });
      }),
    ]),
  );
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const path = e.notification.data?.path || '/notifs';
  e.waitUntil(
    windows().then(async ([w]) => {
      if (!w) return self.clients.openWindow(path);
      await w.focus();
      w.postMessage({ habits: 'open', path });
    }),
  );
});
