/**
 * The mock providers. They use no network and no API key, and the same input
 * gives the same output. Local development and the tests use them.
 *
 * The mock director reads the words with fixed rules. The mock image is an
 * SVG drawing: a sheet draws a simple creature, and a scene puts each
 * reference sheet on the ground, so the page shows that the sheets went to
 * the image provider.
 */
import type {
  AudioProvider,
  CharacterBrief,
  Direction,
  Director,
  DirectorInput,
  ImageProvider,
  Media,
} from './types';

/** FNV-1a. A stable number from a string. */
const hash = (value: string) => {
  let h = 0x811c9dc5;
  for (let i = 0; i < value.length; i++) {
    h ^= value.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
};

const escapeXml = (value: string) =>
  value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

// ---------------------------------------------------------------- director

const TITLES =
  'Mr|Mrs|Miss|Ms|Sir|Lady|King|Queen|Prince|Princess|Captain|Doctor|Dr|Old|Little|Big';
const TITLED_NAME = new RegExp(`\\b(?:${TITLES})\\.? [A-Z][\\w'-]+`, 'g');
const ROLE: Record<string, string> = {
  sir: 'a brave knight in shining armour',
  lady: 'a kind lady in a long cloak',
  king: 'a jolly king with a gold crown',
  queen: 'a wise queen with a silver crown',
  prince: 'a young prince with a small crown',
  princess: 'a young princess with a small crown',
  captain: 'a ship captain with a big hat',
  doctor: 'a gentle doctor with round glasses',
  dr: 'a gentle doctor with round glasses',
};

const SOUNDS: [RegExp, string][] = [
  [/forest|wood|tree/i, 'soft wind in the trees, a few birds'],
  [/sea|ocean|beach|ship|boat/i, 'gentle waves on a beach'],
  [/castle|battle|sword|knight/i, 'a far trumpet, a flag in the wind'],
  [/rain|storm/i, 'soft rain on a roof'],
  [/night|moon|star|sleep|bed/i, 'quiet night, crickets'],
  [/river|stream|lake/i, 'a small stream over stones'],
];

const sentences = (value: string) =>
  value
    .split(/(?<=[.!?])\s+/)
    .map((s) => s.trim())
    .filter(Boolean);

const captionOf = (value: string) => {
  const words = value
    .replace(/[.!?,;:]+$/g, '')
    .split(/\s+/)
    .slice(0, 8);
  // A caption that the limit cut must not end on a small word ("over the").
  while (
    words.length > 3 &&
    /^(a|an|the|to|of|in|on|at|and|over|with|his|her|their)$/i.test(
      words.at(-1) ?? '',
    )
  ) {
    words.pop();
  }
  const short = words.join(' ');
  return short.charAt(0).toUpperCase() + short.slice(1);
};

const findKnown = (value: string, characters: CharacterBrief[]) =>
  characters.filter((c) => value.toLowerCase().includes(c.name.toLowerCase()));

const inventLook = (name: string) => {
  const [title, ...rest] = name.replace('.', '').split(' ');
  const role = ROLE[title.toLowerCase()];
  if (role) return role;
  return `a friendly ${rest.join(' ').toLowerCase()} with kind eyes`;
};

const soundOf = (value: string) =>
  SOUNDS.find(([re]) => re.test(value))?.[1] ?? '';

const nextSummary = (summary: string, caption: string) =>
  `${summary} ${caption}.`.trim().slice(-400);

/** "let's design ...": the name, then the look. */
const parseDesign = (rest: string): CharacterBrief => {
  const cleaned = rest.replace(
    /^(this|a|an|the|new|character|called|named|:|,|\s)+/gi,
    '',
  );
  const called =
    /(.*?)\b(?:called|named)\s+([A-Z][\w'-]*(?: [A-Z][\w'-]*)?)(.*)/.exec(
      cleaned,
    );
  if (called) {
    const look = `${called[1]} ${called[3]}`.replace(/\s+/g, ' ').trim();
    return {
      name: called[2],
      description:
        look.replace(/^[,.:\s]+|[,.\s]+$/g, '') || inventLook(called[2]),
    };
  }
  const titled = cleaned.match(TITLED_NAME)?.[0];
  const capital = /^([A-Z][\w'-]*(?: [A-Z][\w'-]*)*)/.exec(cleaned)?.[1];
  const name = titled ?? capital ?? cleaned.split(/\s+/).slice(0, 2).join(' ');
  const look = cleaned
    .replace(name, '')
    .replace(/^[\s,.:;-]*(?:(?:he|she|it|they|who) (?:is|are)\s+)?/i, '')
    .replace(/[.\s]+$/, '');
  return {
    name: name.replace(/[.,]+$/, ''),
    description: look || inventLook(name),
  };
};

const mockDirect = (input: DirectorInput): Direction => {
  const heard = input.heard.replace(/\s+/g, ' ').trim();
  const base = { cast: [], newCharacters: [], sound: '', imagePrompt: '' };
  if (heard.replace(/[^a-z]/gi, '').length < 4) {
    return { ...base, kind: 'wait', caption: '', summary: input.summary };
  }

  const design = /\blet'?s (?:design|create|make|invent|draw)\s+(.+)/i.exec(
    heard,
  );
  if (design && !/\bsee\b/i.test(design[0].slice(0, 12))) {
    const character = parseDesign(design[1]);
    const caption = `Meet ${character.name}`;
    return {
      ...base,
      kind: 'design',
      caption,
      character,
      cast: [character.name],
      summary: nextSummary(input.summary, caption),
    };
  }

  const change =
    /\blet'?s change (?:what |how )?(.+?) looks?(?: like)?\b[\s,.:-]*(.*)/i.exec(
      heard,
    ) ??
    /\b(?:let'?s )?give (.+?) (an? .+)/i.exec(heard) ??
    /\b(.+?) (?:gets|got|now has|has got) (an? (?:\w+ ){0,3}(?:scar|wound|scratch|bandage|plaster|hat|crown|cloak|cape|eye ?patch)\b.*)/i.exec(
      heard,
    );
  if (change) {
    const known = findKnown(change[1], input.characters)[0];
    if (known) {
      const detail = change[2].replace(/[.\s]+$/, '');
      const character = {
        name: known.name,
        description: detail
          ? `${known.description}; now ${detail}`
          : `${known.description}; with a new look`,
      };
      const caption = `${known.name} looks different now`;
      return {
        ...base,
        kind: 'edit',
        caption,
        character,
        cast: [known.name],
        summary: nextSummary(input.summary, caption),
      };
    }
  }

  const see = /\blet'?s see (.+)/i.exec(heard);
  const moment = see ? see[1] : sentences(heard).slice(-2).join(' ');
  const lastSentence = see ? see[1] : (sentences(heard).at(-1) ?? heard);
  const known = findKnown(moment, input.characters);
  const fresh = [...new Set(moment.match(TITLED_NAME) ?? [])]
    .filter(
      (name) =>
        !input.characters.some(
          (c) => c.name.toLowerCase() === name.toLowerCase(),
        ),
    )
    .map((name) => ({ name, description: inventLook(name) }));
  const caption = captionOf(lastSentence);
  return {
    kind: 'scene',
    caption,
    imagePrompt: moment.replace(/[.\s]+$/, ''),
    cast: [...known.map((c) => c.name), ...fresh.map((c) => c.name)],
    newCharacters: fresh,
    sound: soundOf(moment),
    summary: nextSummary(input.summary, caption),
  };
};

const mockDirector: Director = {
  id: 'mock',
  label: 'Mock director (fixed rules, no API key)',
  direct: async (input) => mockDirect(input),
};

// ------------------------------------------------------------------- image

const svgMedia = (svg: string): Media => ({
  bytes: new TextEncoder().encode(svg),
  contentType: 'image/svg+xml',
});

const W = 1024;
const H = 768;

/** One creature. The name gives the colour, and the prompt gives the rest. */
const creature = (name: string, prompt: string) => {
  const hue = hash(name.toLowerCase()) % 360;
  const seed = hash(prompt);
  const ears = seed % 3;
  const eye = 10 + ((seed >> 3) % 8);
  const belly = (hue + 40) % 360;
  const earShapes = [
    `<circle cx="-70" cy="-150" r="42"/><circle cx="70" cy="-150" r="42"/>`,
    `<path d="M-95 -120 L-70 -215 L-30 -140Z"/><path d="M95 -120 L70 -215 L30 -140Z"/>`,
    `<ellipse cx="-60" cy="-190" rx="22" ry="62"/><ellipse cx="60" cy="-190" rx="22" ry="62"/>`,
  ];
  const extra = [
    '',
    `<path d="M-60 -182 L0 -240 L60 -182Z" fill="hsl(${(hue + 180) % 360} 70% 55%)"/>`,
    `<rect x="-80" y="-20" width="160" height="26" rx="13" fill="hsl(${(hue + 120) % 360} 70% 50%)"/>`,
    `<path d="M30 -110 l34 26 M64 -110 l-34 26" stroke="#7a2c2c" stroke-width="7" stroke-linecap="round"/>`,
  ][(seed >> 7) % 4];
  return `<g fill="hsl(${hue} 55% 55%)">
    ${earShapes[ears]}
    <ellipse cx="0" cy="60" rx="120" ry="140"/>
    <circle cx="0" cy="-100" r="100"/>
    <ellipse cx="0" cy="80" rx="70" ry="90" fill="hsl(${belly} 60% 82%)"/>
    <circle cx="-36" cy="-112" r="${eye}" fill="#1d1d2b"/><circle cx="36" cy="-112" r="${eye}" fill="#1d1d2b"/>
    <ellipse cx="0" cy="-78" rx="16" ry="11" fill="#1d1d2b"/>
    <path d="M-26 -58 Q0 -36 26 -58" stroke="#1d1d2b" stroke-width="6" fill="none" stroke-linecap="round"/>
    ${extra}
  </g>`;
};

const sheetName = (prompt: string) =>
  /(?:Character sheet of|new look of) (.+?):/.exec(prompt)?.[1] ?? 'Character';

const mockSheet = (prompt: string) => {
  const name = sheetName(prompt);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">
  <rect width="${W}" height="${H}" fill="#f4ecdc"/>
  <ellipse cx="${W / 2}" cy="640" rx="210" ry="30" fill="#d9cdb4"/>
  <g transform="translate(${W / 2} 430) scale(1.15)">${creature(name, prompt)}</g>
  <text x="${W / 2}" y="725" text-anchor="middle" font-family="Georgia, serif" font-size="44" fill="#3b3226">${escapeXml(name)}</text>
</svg>`;
};

const mockScene = async (request: Parameters<ImageProvider['generate']>[0]) => {
  const seed = hash(request.prompt);
  const sky = seed % 360;
  const ground = (sky + 110) % 360;
  const slots = request.references.length;
  const cast = await Promise.all(
    request.references.map(async (ref, i) => {
      const x = ((i + 1) * W) / (slots + 1) - 150;
      return `<image href="${await ref.dataUri()}" x="${x}" y="330" width="300" height="225"/>`;
    }),
  );
  const moment = request.prompt.split('. ')[0].slice(0, 90);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">
  <defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="hsl(${sky} 55% 30%)"/><stop offset="1" stop-color="hsl(${(sky + 40) % 360} 60% 70%)"/>
  </linearGradient></defs>
  <rect width="${W}" height="${H}" fill="url(#sky)"/>
  <circle cx="${150 + (seed % 700)}" cy="${90 + ((seed >> 5) % 90)}" r="52" fill="#fff6cf" opacity="0.9"/>
  <path d="M0 520 Q260 ${400 + ((seed >> 9) % 90)} 520 500 T1024 480 V768 H0Z" fill="hsl(${ground} 40% 38%)"/>
  <path d="M0 600 Q300 540 600 600 T1024 580 V768 H0Z" fill="hsl(${ground} 45% 30%)"/>
  ${cast.join('\n  ')}
  <text x="${W / 2}" y="735" text-anchor="middle" font-family="Georgia, serif" font-size="26" fill="#fff" opacity="0.85">${escapeXml(moment)}</text>
</svg>`;
};

const mockImage: ImageProvider = {
  id: 'mock',
  label: 'Mock pictures (SVG drawings, no API key)',
  generate: async (request) =>
    svgMedia(
      request.purpose === 'sheet'
        ? mockSheet(request.prompt)
        : await mockScene(request),
    ),
};

// ------------------------------------------------------------------- audio

/** A soft two-note pad, 3 seconds, as a WAV file. The prompt sets the notes. */
const mockTone = (prompt: string): Media => {
  const rate = 22050;
  const count = rate * 3;
  const low = 110 + (hash(prompt) % 12) * 9;
  const data = new DataView(new ArrayBuffer(44 + count * 2));
  const ascii = (at: number, value: string) => {
    for (let i = 0; i < value.length; i++) {
      data.setUint8(at + i, value.charCodeAt(i));
    }
  };
  ascii(0, 'RIFF');
  data.setUint32(4, 36 + count * 2, true);
  ascii(8, 'WAVEfmt ');
  data.setUint32(16, 16, true);
  data.setUint16(20, 1, true);
  data.setUint16(22, 1, true);
  data.setUint32(24, rate, true);
  data.setUint32(28, rate * 2, true);
  data.setUint16(32, 2, true);
  data.setUint16(34, 16, true);
  ascii(36, 'data');
  data.setUint32(40, count * 2, true);
  for (let i = 0; i < count; i++) {
    const t = i / rate;
    // The level goes up and down one time, so the loop has no click.
    const level = Math.sin((Math.PI * i) / count) ** 2 * 0.25;
    const wave =
      Math.sin(2 * Math.PI * low * t) +
      0.6 * Math.sin(2 * Math.PI * low * 1.5 * t);
    data.setInt16(44 + i * 2, Math.round(wave * level * 20000), true);
  }
  return { bytes: new Uint8Array(data.buffer), contentType: 'audio/wav' };
};

const mockAudio: AudioProvider = {
  id: 'mock',
  label: 'Mock sound (a soft tone, no API key)',
  generate: async (prompt) => mockTone(prompt),
};

export { hash, mockAudio, mockDirect, mockDirector, mockImage };
