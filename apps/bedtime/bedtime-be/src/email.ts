import nodemailer from 'nodemailer';
import type { Config } from './config';

const escapeHtml = (value: string) =>
  value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');

const isEmailConfigured = (smtp: Config['smtp']) =>
  Boolean(smtp.host && smtp.user && smtp.pass);

/** Sends the sign-in link. The keys are SMTP_HOST, SMTP_PORT, SMTP_USER, SMTP_PASS, SMTP_FROM. */
const createMailer = (smtp: Config['smtp']) => {
  const transport = nodemailer.createTransport({
    host: smtp.host,
    port: smtp.port,
    secure: smtp.port === 465,
    auth: { user: smtp.user, pass: smtp.pass },
  });
  return async (to: string, link: string) => {
    await transport.sendMail({
      from: smtp.from,
      to,
      subject: 'Sign in to Bedtime',
      text: `Sign in to Bedtime:\n\n${link}\n\nThe link works one time, for 15 minutes. If you did not ask for it, ignore this mail.`,
      html: `<p>Sign in to Bedtime:</p><p><a href="${escapeHtml(link)}">Sign in</a></p><p>The link works one time, for 15 minutes. If you did not ask for it, ignore this mail.</p>`,
    });
  };
};

type Mailer = ReturnType<typeof createMailer>;

export { createMailer, isEmailConfigured };
export type { Mailer };
