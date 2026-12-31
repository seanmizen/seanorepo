import type { ReactNode } from 'react';
import { Link } from './route';

const Part = ({ title, children }: { title: string; children: ReactNode }) => (
  <section>
    <h2>{title}</h2>
    {children}
  </section>
);

/**
 * /privacy, signed in or not (REQ-HABITS-030). Each statement must be true
 * for the code and the server: change this page together with them.
 */
export const PrivacyPage = ({ back }: { back: ReactNode }) => (
  <main className="page">
    {back}
    <header className="head">
      <h1>Privacy policy</h1>
    </header>
    <div className="policy">
      <p className="muted small">Last updated 31 December 2026</p>
      <p>
        Sean Mizen runs Habits. We use your data to run the app, and to send you
        sign-in codes and whatever is switched on in your settings. We don’t
        sell it, show ads or use analytics.
      </p>
      <Part title="What we store">
        <ul>
          <li>Your email address, username and name.</li>
          <li>Your habits and what you log.</li>
          <li>Who you follow and who follows you.</li>
          <li>Your notif tray and your settings.</li>
          <li>
            If you turn on notifications, the address your browser gives us for
            sending them.
          </li>
        </ul>
      </Part>
      <Part title="Who can see it">
        <p>You choose who can find you, in your settings:</p>
        <ul>
          <li>
            Everyone: anyone with a Habits account can find you by your name or
            username.
          </li>
          <li>
            People with my username: only someone with your exact username or
            your invite link can find you.
          </li>
          <li>
            Private profile: only people who already follow you can open your
            page.
          </li>
        </ul>
        <p>
          People who can open your page see your name, how many people you
          follow and are followed by, when you paused tracking, your habits that
          aren’t private, and what you log for them. They can follow you without
          asking. You can remove a follower.
        </p>
        <p>
          The people you follow can always see your name and username. Unless
          your profile is private, anyone with your invite link can see your
          name, even without an account. If you let others use one of your
          habits, everyone on Habits can see its name. They see your username
          too if you chose Everyone.
        </p>
        <p>
          The people who run the Habits app can read everything except your
          private habits.
        </p>
      </Part>
      <Part title="Private habits">
        <p>
          Private habits are encrypted on your device before they reach us, so
          we can’t read their names or what you log. We can see how many you
          have, which days have an entry, and when you saved it.
        </p>
        <p>
          If a habit was private before we added encryption, we can read it
          until you encrypt it on the Private habits page.
        </p>
      </Part>
      <Part title="Other companies">
        <p>
          We store your data on our own server. Traffic to and from Habits goes
          through Cloudflare. Our emails are sent with Gmail, so Google handles
          your email address and what the email says.
        </p>
        <p>
          Notifications go through the company behind your browser, such as
          Apple, Google, Mozilla or Microsoft. We encrypt them, so that company
          can’t read what they say.
        </p>
      </Part>
      <Part title="On your device">
        <p>
          We use one cookie, which keeps you signed in. Your browser also saves
          your light or dark setting, your answer about notifications and, while
          your private habits are unlocked, what it needs to open them.
        </p>
      </Part>
      <Part title="How long we keep it">
        <p>
          We keep your data until you delete it or ask us to. When you remove a
          habit, we keep what you logged so you can put it back. You can then
          delete it for good.
        </p>
        <p>
          Deleted data can stay in our backups until we delete those too. If
          other people use a habit you shared, they keep their copy of it.
        </p>
      </Part>
      <Part title="Your rights">
        <p>
          You can ask for a copy of your data, or ask us to correct it or delete
          your account. Reply to any email from Habits.
        </p>
        <p>
          If you’re unhappy with how we handle your data, you can complain to
          the Information Commissioner’s Office at{' '}
          <a className="text-link" href="https://ico.org.uk">
            ico.org.uk
          </a>
          .
        </p>
      </Part>
    </div>
  </main>
);

export const PrivacyLink = ({ center }: { center?: boolean }) => (
  <Link className={center ? 'link center-link' : 'link'} href="/privacy">
    Privacy policy
  </Link>
);
