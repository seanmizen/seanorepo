import Stripe from 'stripe';
import type { Config } from './config';
import type { User } from './db';
import { PACKS, type Pack } from './ideas';

/** A paid checkout: who gets the tokens, how many, and the id that makes it count one time. */
type Purchase = { userId: number; pack: Pack; ref: string };

type Billing = {
  /** Makes a Stripe Checkout page for one pack. Returns its URL. */
  createCheckout: (user: User, pack: Pack) => Promise<string>;
  /**
   * Checks the signature of a webhook and reads the event. Returns the
   * purchase of a paid checkout, or null for each other event. Throws when
   * the signature is wrong.
   */
  readWebhook: (rawBody: Buffer, signature: string) => Promise<Purchase | null>;
};

const packById = (id: unknown) => PACKS.find((pack) => pack.id === id);

/**
 * Stripe Checkout, one payment for one pack. The tokens come only from the
 * signed webhook, never from the page that Stripe sends the customer back
 * to: a customer can open that page with no payment.
 */
const createBilling = (
  config: Config,
  stripe = new Stripe(config.stripe.secretKey),
): Billing => ({
  createCheckout: async (user, pack) => {
    const session = await stripe.checkout.sessions.create({
      mode: 'payment',
      customer_email: user.email,
      client_reference_id: String(user.id),
      metadata: { userId: String(user.id), packId: pack.id },
      line_items: [
        {
          quantity: 1,
          price_data: {
            currency: 'gbp',
            unit_amount: pack.pence,
            product_data: { name: `Bedtime: ${pack.label}` },
          },
        },
      ],
      success_url: `${config.publicUrl}/#paid`,
      cancel_url: `${config.publicUrl}/`,
    });
    if (!session.url) throw new Error('Stripe gave no checkout URL.');
    return session.url;
  },
  readWebhook: async (rawBody, signature) => {
    const event = await stripe.webhooks.constructEventAsync(
      rawBody,
      signature,
      config.stripe.webhookSecret,
    );
    if (
      event.type !== 'checkout.session.completed' &&
      event.type !== 'checkout.session.async_payment_succeeded'
    ) {
      return null;
    }
    const session = event.data.object;
    // A completed checkout with a slow payment method is not paid yet.
    if (session.payment_status !== 'paid') return null;
    const pack = packById(session.metadata?.packId);
    const userId = Number(session.metadata?.userId);
    if (!pack || !Number.isInteger(userId)) return null;
    return { userId, pack, ref: session.id };
  },
});

export { createBilling, packById };
export type { Billing, Purchase };
