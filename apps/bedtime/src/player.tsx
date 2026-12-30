import {
  type FC,
  type FormEvent,
  useCallback,
  useEffect,
  useRef,
  useState,
} from 'react';
import {
  type ApiError,
  api,
  type Character,
  type Config,
  type Scene,
  type Settings,
  type StoryEvent,
} from './api';
import { Lab } from './lab';
import {
  browserCanListen,
  type Listener,
  listenWithBrowser,
  listenWithServer,
} from './listen';

type Props = { storyId: string; config: Config; onLeave: () => void };

const WORKING: Record<string, string> = {
  listen: 'Listening to the story…',
  scene: 'Painting the scene…',
  design: 'Drawing a new character…',
  edit: 'Changing a character…',
};

const Player: FC<Props> = ({ storyId, config, onLeave }) => {
  const [title, setTitle] = useState('');
  const [settings, setSettings] = useState<Settings | null>(null);
  const [scenes, setScenes] = useState<Scene[]>([]);
  const [characters, setCharacters] = useState<Character[]>([]);
  /** The scene on show. null follows the newest scene. */
  const [pinned, setPinned] = useState<number | null>(null);
  const [tokens, setTokens] = useState<number | null>(null);
  const [working, setWorking] = useState('');
  const [heard, setHeard] = useState('');
  const [interim, setInterim] = useState('');
  const [notice, setNotice] = useState('');
  const [paused, setPaused] = useState(false);
  const [listening, setListening] = useState(false);
  const [labOpen, setLabOpen] = useState(false);
  const [typed, setTyped] = useState('');
  const audio = useRef<HTMLAudioElement>(null);
  const listener = useRef<Listener | null>(null);

  // The state of the story, then each event as it happens.
  useEffect(() => {
    let source: EventSource | null = null;
    let closed = false;
    const onEvent = (event: StoryEvent) => {
      if (event.type === 'heard') {
        setHeard(event.text);
        setInterim('');
      } else if (event.type === 'working') {
        setWorking(WORKING[event.kind] ?? '');
      } else if (event.type === 'scene') {
        setScenes((all) =>
          all.some((s) => s.id === event.scene.id)
            ? all
            : [...all, event.scene],
        );
        setPinned(null);
        setWorking('');
      } else if (event.type === 'character') {
        // A changed character keeps its place in the row.
        setCharacters((all) =>
          all.some((c) => c.name === event.character.name)
            ? all.map((c) =>
                c.name === event.character.name ? event.character : c,
              )
            : [...all, event.character],
        );
      } else if (event.type === 'balance') {
        setTokens(event.tokens);
        setWorking('');
        if (event.tokens > 0) setPaused(false);
      } else if (event.type === 'settings') {
        setSettings(event.settings);
      } else if (event.type === 'title') {
        setTitle(event.title);
      } else if (event.type === 'notice') {
        setNotice(event.message);
      } else if (event.type === 'paused') {
        setPaused(true);
      }
    };
    api
      .story(storyId)
      .then((story) => {
        if (closed) return;
        setTitle(story.title);
        setSettings(story.settings);
        setScenes(story.scenes);
        setCharacters(story.characters);
        source = api.events(storyId);
        source.onmessage = (message) => onEvent(JSON.parse(message.data));
      })
      .catch((err: ApiError) => setNotice(err.message));
    return () => {
      closed = true;
      source?.close();
    };
  }, [storyId]);

  const say = useCallback(
    (text: string) => {
      api.say(storyId, text).catch((err: ApiError) => setNotice(err.message));
    },
    [storyId],
  );

  const mode = settings?.listen ?? '';

  // The microphone follows `listening` and the source of words.
  useEffect(() => {
    if (!listening || !mode || mode === 'typed') return;
    const handlers = {
      onWords: say,
      onInterim: setInterim,
      onError: (message: string) => {
        setNotice(message);
        setListening(false);
      },
    };
    if (mode === 'browser') {
      if (!browserCanListen()) {
        handlers.onError(
          'This browser has no speech recognition. Type the story, or choose a different source of words in the lab.',
        );
        return;
      }
      listener.current = listenWithBrowser(handlers);
    } else {
      listener.current = listenWithServer(
        (recording) => api.listen(storyId, recording),
        handlers,
      );
    }
    return () => {
      listener.current?.stop();
      listener.current = null;
    };
  }, [listening, mode, say, storyId]);

  // The screen stays on while the story runs.
  useEffect(() => {
    if (!listening || !('wakeLock' in navigator)) return;
    let lock: WakeLockSentinel | null = null;
    const take = () =>
      navigator.wakeLock
        .request('screen')
        .then((sentinel) => {
          lock = sentinel;
        })
        .catch(() => {});
    take();
    // The browser drops the lock when the page goes to the background.
    const again = () => document.visibilityState === 'visible' && take();
    document.addEventListener('visibilitychange', again);
    return () => {
      document.removeEventListener('visibilitychange', again);
      lock?.release();
    };
  }, [listening]);

  const scene =
    pinned === null ? scenes.at(-1) : scenes.find((s) => s.id === pinned);
  const index = scene ? scenes.indexOf(scene) : -1;
  const soundOn = settings?.sound ?? false;

  // The sound of the scene on show, in a loop.
  useEffect(() => {
    const player = audio.current;
    if (!player) return;
    if (soundOn && scene?.audio) {
      player.src = scene.audio;
      player.volume = 0.35;
      player.play().catch(() => {});
    } else {
      player.pause();
    }
  }, [scene?.audio, soundOn]);

  const change = (patch: Partial<Settings>) => {
    // The page changes at once. The server answers with the values it kept.
    setSettings((current) => (current ? { ...current, ...patch } : current));
    api
      .saveSettings(storyId, patch)
      .then((answer) => setSettings(answer.settings))
      .catch((err: ApiError) => setNotice(err.message));
  };

  const submitTyped = (event: FormEvent) => {
    event.preventDefault();
    if (!typed.trim()) return;
    say(typed);
    setTyped('');
  };

  if (!settings) {
    return (
      <main className="page page-quiet">
        {notice || '…'}
        {notice && (
          <button type="button" className="button" onClick={onLeave}>
            Back
          </button>
        )}
      </main>
    );
  }

  return (
    <main className="player">
      <div className="stage">
        {scene ? (
          // The key makes a new element for each scene, so the fade runs again.
          <img
            key={scene.id}
            className={settings.drift ? 'picture picture-drift' : 'picture'}
            src={scene.image}
            alt={scene.caption}
          />
        ) : (
          <div className="stage-empty">
            <div className="moon" aria-hidden="true" />
            <p>
              {mode === 'typed'
                ? 'Type the first words of your story.'
                : 'Press Start, and tell your story.'}
            </p>
            <p className="small">
              “Let’s design Mr Bear, a big brown bear with a red scarf.”
              <br />
              “Let’s see Mr Bear next to Sir Gallbalot.”
              <br />
              “Let’s change what Mr Bear looks like.”
            </p>
          </div>
        )}
        {scene && settings.captions && scene.caption && (
          <p key={`c${scene.id}`} className="caption">
            {scene.caption}
          </p>
        )}
        {index > 0 && (
          <button
            type="button"
            className="step step-back"
            aria-label="The picture before"
            onClick={() => setPinned(scenes[index - 1].id)}
          />
        )}
        {index >= 0 && index < scenes.length - 1 && (
          <button
            type="button"
            className="step step-on"
            aria-label="The next picture"
            onClick={() =>
              setPinned(
                index + 1 === scenes.length - 1 ? null : scenes[index + 1].id,
              )
            }
          />
        )}
      </div>

      <header className="player-top">
        <button
          type="button"
          className="chip"
          onClick={onLeave}
          aria-label="Leave the story"
        >
          ‹ {title || 'Story'}
        </button>
        <span className="cast">
          {characters
            .filter((c) => c.image)
            .map((c) => (
              <img
                key={c.name}
                src={c.image ?? ''}
                alt={c.name}
                title={`${c.name}: ${c.description}`}
              />
            ))}
        </span>
        <span className="chip" title="One picture uses one token">
          {tokens ?? '…'}
        </span>
      </header>

      <footer className="player-bottom">
        <p className="status" aria-live="polite">
          {paused
            ? 'No pictures left. Leave the story to get more.'
            : notice || working || interim || heard}
        </p>
        {mode === 'typed' && (
          <form className="typed" onSubmit={submitTyped}>
            <input
              value={typed}
              onChange={(event) => setTyped(event.target.value)}
              placeholder="Type the story…"
              aria-label="The words of the story"
            />
            <button type="submit" className="button">
              Say
            </button>
          </form>
        )}
        <div className="controls">
          <button
            type="button"
            className={settings.captions ? 'round round-on' : 'round'}
            aria-pressed={settings.captions}
            onClick={() => change({ captions: !settings.captions })}
          >
            Aa
          </button>
          {mode !== 'typed' && (
            <button
              type="button"
              className={listening ? 'mic mic-on' : 'mic'}
              aria-pressed={listening}
              onClick={() => {
                setNotice('');
                setListening(!listening);
              }}
            >
              {listening ? 'Listening' : 'Start'}
            </button>
          )}
          <button
            type="button"
            className={settings.sound ? 'round round-on' : 'round'}
            aria-pressed={settings.sound}
            onClick={() => change({ sound: !settings.sound })}
          >
            ♪
          </button>
          <button
            type="button"
            className="round"
            aria-label="Story settings"
            onClick={() => setLabOpen(true)}
          >
            ⚙
          </button>
        </div>
      </footer>

      {/* biome-ignore lint/a11y/useMediaCaption: a background sound has no words. */}
      <audio ref={audio} loop />
      {labOpen && (
        <Lab
          config={config}
          settings={settings}
          onChange={change}
          onClose={() => setLabOpen(false)}
        />
      )}
    </main>
  );
};

export { Player };
