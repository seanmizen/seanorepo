/** Reads the environment one time. The README has the table of variables. */

type LogLevel = 'error' | 'warn' | 'info' | 'debug';

type Config = {
  port: number;
  production: boolean;
  logLevel: LogLevel;
  /** The directory of the SQLite file. */
  dbPath: string;
  /** The directory of the pictures and sounds. */
  mediaPath: string;
  /** The site origin. Magic links and media URLs start with it. */
  publicUrl: string;
  sessionSecret: string;
  /** When it holds an address, only these addresses can sign in. */
  allowedEmails: string[];
  /** Show the sign-in link on the page and give tokens with no payment. */
  devMode: boolean;
  smtp: {
    host: string;
    port: number;
    user: string;
    pass: string;
    from: string;
  };
  stripe: { secretKey: string; webhookSecret: string };
  anthropic: { apiKey: string; model: string };
  openaiCompat: { baseUrl: string; apiKey: string; model: string };
  fal: {
    key: string;
    imageModel: string;
    imageEditModel: string;
    imageExtra: Record<string, unknown>;
    imageEditExtra: Record<string, unknown>;
    /** 'url' sends media URLs to fal. 'data' sends data URIs. */
    referenceMode: 'url' | 'data';
    soundModel: string;
    sttModel: string;
  };
  defaults: { director: string; image: string; audio: string; listen: string };
  /**
   * The reason the server cannot serve, or null. Production with no secret
   * file answers 503 and does not stop, so the container does not restart
   * in a loop.
   */
  notConfigured: string | null;
};

const DEV_SECRET = 'dev-secret-change-in-production';
const LEVELS: LogLevel[] = ['error', 'warn', 'info', 'debug'];

const json = (name: string, value: string | undefined, fallback: string) => {
  try {
    const parsed: unknown = JSON.parse(value || fallback);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
  } catch {
    // The error below names the variable.
  }
  throw new Error(`${name} must be a JSON object.`);
};

const isLocal = (url: string) =>
  /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(:|\/|$)/.test(url);

const readConfig = (env: Record<string, string | undefined> = process.env) => {
  const production = env.NODE_ENV === 'production';
  const logLevel = (env.LOG_LEVEL ?? 'info') as LogLevel;
  if (!LEVELS.includes(logLevel)) {
    throw new Error('LOG_LEVEL must be error, warn, info or debug.');
  }
  const publicUrl = (env.PUBLIC_URL ?? 'http://localhost:4150').replace(
    /\/$/,
    '',
  );
  const sessionSecret = env.SESSION_SECRET ?? DEV_SECRET;
  const devMode = !production && env.DEV_MODE !== 'false';
  const referenceMode =
    env.FAL_REFERENCE_MODE ?? (isLocal(publicUrl) ? 'data' : 'url');
  if (referenceMode !== 'url' && referenceMode !== 'data') {
    throw new Error('FAL_REFERENCE_MODE must be url or data.');
  }

  let notConfigured: string | null = null;
  if (production && sessionSecret === DEV_SECRET) {
    notConfigured = 'SESSION_SECRET is not set.';
  } else if (production && !(env.SMTP_HOST && env.SMTP_USER && env.SMTP_PASS)) {
    notConfigured = 'SMTP_HOST, SMTP_USER and SMTP_PASS are not set.';
  } else if (production && env.STRIPE_SECRET_KEY && !env.FAL_KEY) {
    // A customer must not pay for a mock picture.
    notConfigured = 'Payments are on, and FAL_KEY is not set.';
  }

  const config: Config = {
    port: Number(env.PORT ?? 4151),
    production,
    logLevel,
    dbPath: env.DB_PATH ?? './data/db',
    mediaPath: env.MEDIA_PATH ?? './data/media',
    publicUrl,
    sessionSecret,
    allowedEmails: (env.ALLOWED_EMAILS ?? '')
      .split(',')
      .map((email) => email.trim().toLowerCase())
      .filter(Boolean),
    devMode,
    smtp: {
      host: env.SMTP_HOST ?? '',
      port: Number(env.SMTP_PORT ?? 587),
      user: env.SMTP_USER ?? '',
      pass: env.SMTP_PASS ?? '',
      from: env.SMTP_FROM ?? env.SMTP_USER ?? '',
    },
    stripe: {
      secretKey: env.STRIPE_SECRET_KEY ?? '',
      webhookSecret: env.STRIPE_WEBHOOK_SECRET ?? '',
    },
    anthropic: {
      apiKey: env.ANTHROPIC_API_KEY ?? '',
      model: env.ANTHROPIC_MODEL ?? 'claude-haiku-5-5',
    },
    openaiCompat: {
      baseUrl: (env.OPENAI_COMPAT_BASE_URL ?? '').replace(/\/$/, ''),
      apiKey: env.OPENAI_COMPAT_API_KEY ?? '',
      model: env.OPENAI_COMPAT_MODEL ?? '',
    },
    fal: {
      key: env.FAL_KEY ?? '',
      imageModel: env.FAL_IMAGE_MODEL ?? 'fal-ai/nano-banana-2',
      imageEditModel: env.FAL_IMAGE_EDIT_MODEL ?? 'google/nano-banana-2.1/edit',
      imageExtra: json(
        'FAL_IMAGE_EXTRA',
        env.FAL_IMAGE_EXTRA,
        '{"output_format":"jpeg"}',
      ),
      imageEditExtra: json(
        'FAL_IMAGE_EDIT_EXTRA',
        env.FAL_IMAGE_EDIT_EXTRA,
        '{"output_format":"jpeg","resolution":"1K","thinking_level":"minimal"}',
      ),
      referenceMode,
      soundModel: env.FAL_SOUND_MODEL ?? 'elevenlabs/sound-effects/v3',
      sttModel: env.FAL_STT_MODEL ?? 'fal-ai/wizper',
    },
    defaults: {
      director: env.DEFAULT_DIRECTOR ?? '',
      image: env.DEFAULT_IMAGE ?? '',
      audio: env.DEFAULT_AUDIO ?? '',
      listen: env.DEFAULT_LISTEN ?? '',
    },
    notConfigured,
  };
  return config;
};

export { DEV_SECRET, readConfig };
export type { Config, LogLevel };
