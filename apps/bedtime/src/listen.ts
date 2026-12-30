/**
 * The ways the page gets the words of the storyteller.
 *
 * - `browser`: the speech recognition of the browser. It costs nothing. On
 *   iOS Safari it can stop for good after the page plays a sound, so the
 *   page does not use it together with scene sounds on an iPhone.
 * - a server transcriber: the page records short pieces and sends each piece
 *   to POST /api/stories/:id/listen.
 */

type Handlers = {
  /** Words that are final. */
  onWords: (text: string) => void;
  /** Words that can still change. Only the browser gives them. */
  onInterim?: (text: string) => void;
  onError: (message: string) => void;
};

type Listener = { stop: () => void };

type Recognition = {
  continuous: boolean;
  interimResults: boolean;
  lang: string;
  onresult:
    | ((event: {
        resultIndex: number;
        results: ArrayLike<
          ArrayLike<{ transcript: string }> & { isFinal: boolean }
        >;
      }) => void)
    | null;
  onerror: ((event: { error: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
};

const recognitionClass = () => {
  const w = window as unknown as Record<string, new () => Recognition>;
  return w.SpeechRecognition ?? w.webkitSpeechRecognition;
};

const browserCanListen = () => Boolean(recognitionClass());

const isIos = () =>
  /iPad|iPhone|iPod/.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);

const listenWithBrowser = ({
  onWords,
  onInterim,
  onError,
}: Handlers): Listener => {
  const Recognition = recognitionClass();
  const recognition = new Recognition();
  let active = true;
  recognition.continuous = true;
  recognition.interimResults = true;
  recognition.lang = navigator.language || 'en-GB';
  recognition.onresult = (event) => {
    let interim = '';
    for (let i = event.resultIndex; i < event.results.length; i++) {
      const result = event.results[i];
      if (result.isFinal) onWords(result[0].transcript);
      else interim += result[0].transcript;
    }
    onInterim?.(interim);
  };
  recognition.onerror = (event) => {
    if (
      event.error === 'not-allowed' ||
      event.error === 'service-not-allowed'
    ) {
      active = false;
      onError(
        'The microphone is not permitted. Permit it in the browser settings, or type the story.',
      );
    }
    // 'no-speech' and 'aborted' are usual. onend starts the recognition again.
  };
  // The browser stops the recognition after a silence. Start it again.
  recognition.onend = () => {
    if (!active) return;
    try {
      recognition.start();
    } catch {
      setTimeout(() => active && recognition.start(), 500);
    }
  };
  recognition.start();
  return {
    stop: () => {
      active = false;
      recognition.stop();
    },
  };
};

/** The length of one recording. A shorter piece gives the words sooner. */
const PIECE_MS = 6000;
/** A piece that never gets louder than this holds no speech. The page does not send it. */
const QUIET = 0.02;

const listenWithServer = (
  send: (recording: Blob) => Promise<{ heard: string }>,
  { onError }: Handlers,
): Listener => {
  let active = true;
  let stream: MediaStream | null = null;
  let context: AudioContext | null = null;
  let recorder: MediaRecorder | null = null;
  let meter: ReturnType<typeof setInterval> | null = null;

  const record = (analyser: AnalyserNode) => {
    if (!active || !stream) return;
    const chunks: Blob[] = [];
    let loudest = 0;
    const samples = new Float32Array(analyser.fftSize);
    meter = setInterval(() => {
      analyser.getFloatTimeDomainData(samples);
      const rms = Math.sqrt(
        samples.reduce((sum, s) => sum + s * s, 0) / samples.length,
      );
      loudest = Math.max(loudest, rms);
    }, 100);
    // Each piece is a new recorder, so each piece is a complete file.
    recorder = new MediaRecorder(stream);
    recorder.ondataavailable = (event) => chunks.push(event.data);
    recorder.onstop = () => {
      if (meter) clearInterval(meter);
      const type = recorder?.mimeType ?? 'audio/mp4';
      if (loudest >= QUIET && chunks.length) {
        send(new Blob(chunks, { type })).catch(
          (err: Error) => active && onError(err.message),
        );
      }
      record(analyser);
    };
    recorder.start();
    setTimeout(
      () => recorder?.state === 'recording' && recorder.stop(),
      PIECE_MS,
    );
  };

  navigator.mediaDevices
    .getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } })
    .then((media) => {
      if (!active) {
        for (const track of media.getTracks()) track.stop();
        return;
      }
      stream = media;
      context = new AudioContext();
      const analyser = context.createAnalyser();
      analyser.fftSize = 1024;
      context.createMediaStreamSource(media).connect(analyser);
      record(analyser);
    })
    .catch(() => {
      active = false;
      onError(
        'The microphone is not permitted. Permit it in the browser settings, or type the story.',
      );
    });

  return {
    stop: () => {
      active = false;
      if (recorder?.state === 'recording') recorder.stop();
      if (meter) clearInterval(meter);
      for (const track of stream?.getTracks() ?? []) track.stop();
      context?.close();
    },
  };
};

export { browserCanListen, isIos, listenWithBrowser, listenWithServer };
export type { Handlers, Listener };
