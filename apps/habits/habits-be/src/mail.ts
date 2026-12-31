import nodemailer, { type Transporter } from 'nodemailer';

/**
 * Email for habits-be: the sign-in code, the noon reminder, the
 * bothers and the reviews.
 * The SMTP values come from /etc/seanorepo/habits.env.
 */

type Mail = { to: string; subject: string; text: string };
type Mailer = { send: (mail: Mail) => Promise<void>; on: boolean };

type SmtpSettings = {
  host: string;
  port: number;
  user: string;
  pass: string;
  fromName: string;
};

const smtpMailer = (s: SmtpSettings): Mailer => {
  let smtp: Transporter | null = null;
  return {
    on: true,
    send: async ({ to, subject, text }) => {
      smtp ??= nodemailer.createTransport({
        host: s.host,
        port: s.port,
        secure: s.port === 465,
        auth: { user: s.user, pass: s.pass },
      });
      await smtp.sendMail({
        from: { name: s.fromName, address: s.user },
        to,
        subject,
        text,
      });
    },
  };
};

/** No SMTP: no email goes out. Each email goes to `outbox` (tests, local development). */
const offMailer = (outbox: Mail[] = []): Mailer & { outbox: Mail[] } => ({
  on: false,
  outbox,
  send: async (mail) => {
    outbox.push(mail);
  },
});

export { offMailer, smtpMailer };
export type { Mail, Mailer, SmtpSettings };
