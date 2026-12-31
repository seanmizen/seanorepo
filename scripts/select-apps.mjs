#!/usr/bin/env node
/**
 * select-apps.mjs: tells which apps changed since a commit (REQ-DEPLOY-008).
 *
 * Where: the root of the checkout. scripts/prod-docker-all.sh runs it for
 *        `yarn prod:docker --since <sha>`.
 * When:  at each deploy that has a last deployed commit to compare with.
 * Why:   a deploy builds only the apps that changed.
 *
 * Input:  one line `<directory> <name>` for each app, on stdin.
 * Output: one line for each app, with tabs between the fields:
 *           build <name> <reason>
 *           skip  <name>
 *
 * There is no list of inputs for each app. The script reads them from the
 * files that Docker uses:
 *   - the directory of the app
 *   - the compose file: build contexts, dockerfiles, bind mounts, env files,
 *     configs and secrets of each profile other than `dev`
 *   - each dockerfile: the sources of COPY and ADD
 * Two sources get a closer look, because each new app changes them:
 *   - yarn.lock: only the packages that the image installs, transitive ones
 *     included
 *   - the root package.json: only the fields that change an install
 *
 * The script fails in one direction: it builds too much. It selects an app
 * when it cannot find the inputs of the app. On an error that affects each
 * app it exits 1, and prod-docker-all.sh then does every app.
 *
 * It has no dependencies, so it runs before any install.
 */

import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { isAbsolute, join, posix, relative } from 'node:path';
import { pathToFileURL } from 'node:url';

const COMPOSE_FILES = [
  'compose.yaml',
  'compose.yml',
  'docker-compose.yml',
  'docker-compose.yaml',
];

/** Root package.json fields that never change an install in an image. */
const NO_INSTALL_FIELDS = new Set([
  'author',
  'bugs',
  'description',
  'homepage',
  'keywords',
  'license',
  'main',
  'repository',
  'version',
]);

/**
 * Root package.json fields that only an install of the root workspace reads.
 * `yarn workspaces focus <app>` does not install the root workspace.
 */
const ROOT_WORKSPACE_FIELDS = new Set([
  'dependencies',
  'devDependencies',
  'optionalDependencies',
  'peerDependencies',
  'scripts',
]);

/** True when `path` is `input`, or is in the directory `input`. */
const covers = (input, path) =>
  input === '' || path === input || path.startsWith(`${input}/`);

/** An array or a string that names some items, and counts the others. */
const some = (items) =>
  items.length > 3
    ? `${items.slice(0, 3).join(', ')} and ${items.length - 3} more`
    : items.join(', ');

//-----------------------------------------------------------------------------
// The dockerfile
//-----------------------------------------------------------------------------

/** The path in the build context, or an error when it is not a fixed path. */
function contextPath(source) {
  if (source.includes('$')) {
    throw new Error(`the COPY source ${source} has a variable`);
  }
  // A pattern becomes the directory that holds it.
  const wildcard = source.search(/[*?[\\]/);
  const fixed =
    wildcard < 0
      ? source
      : source.slice(0, source.lastIndexOf('/', wildcard) + 1);
  // The leading slash stops `..` at the root of the context, as Docker does.
  return posix.normalize(`/${fixed}`).replace(/^\/|\/$/g, '');
}

/**
 * Reads the inputs of one dockerfile.
 *   sources       paths in the build context
 *   manifest      an install or an image uses the root package.json
 *   rootWorkspace an install includes the root workspace
 */
export function parseDockerfile(text) {
  if (/^\s*#\s*escape\s*=/im.test(text)) {
    throw new Error('the dockerfile has an escape directive');
  }
  const lines = text
    .split(/\r?\n/)
    .filter((line) => !/^\s*(#|$)/.test(line))
    .join('\n')
    .replace(/\\[ \t]*\n/g, ' ')
    .split('\n');

  const sources = new Set();
  const stages = new Map();
  let manifest = false;
  let rootWorkspace = false;
  // `root` is true while package.json in the stage is the root package.json.
  let stage = { root: false, rootDir: '', workdir: '' };

  for (const line of lines) {
    const [, word, rest] = line.match(/^\s*([A-Za-z]+)\s*(.*)$/) ?? [];
    const name = word?.toUpperCase();
    if (/^(RUN|COPY|ADD)$/.test(name) && /<<-?\s*["']?[A-Za-z_]/.test(rest)) {
      throw new Error('the dockerfile has a heredoc');
    }
    if (name === 'ONBUILD') throw new Error('the dockerfile has ONBUILD');

    if (name === 'FROM') {
      manifest ||= stage.root;
      const args = rest.split(/\s+/).filter((arg) => !arg.startsWith('--'));
      stage = {
        ...(stages.get(args[0]?.toLowerCase()) ?? {
          root: false,
          rootDir: '',
          workdir: '',
        }),
      };
      if (args[2]) stages.set(args[2].toLowerCase(), stage);
    } else if (name === 'WORKDIR') {
      stage.workdir = posix.resolve('/', stage.workdir, rest.trim());
    } else if (name === 'RUN') {
      for (const mount of rest.match(/--mount=\S+/g) ?? []) {
        if (/type=bind/.test(mount) && !/from=/.test(mount)) {
          throw new Error('a RUN mounts the build context');
        }
      }
      manifest ||= stage.root;
      // Each yarn command that is not for named workspaces.
      if (
        stage.root &&
        /\byarn\b(?!\s+(workspaces\s+focus|workspace)\s+[\w@])/.test(rest)
      ) {
        rootWorkspace = true;
      }
    } else if (name === 'COPY' || name === 'ADD') {
      const flags = rest.match(/^(--\S+\s+)*/)[0];
      if (/--from=/.test(flags)) continue;
      const args = rest.slice(flags.length).trim();
      const words = args.startsWith('[')
        ? JSON.parse(args)
        : args.split(/\s+/).map((arg) => arg.replace(/^(["'])(.*)\1$/, '$2'));
      const target = words.pop();
      for (const source of words) {
        if (name === 'ADD' && /^(https?:|git@|git:|ssh:)/.test(source)) {
          continue;
        }
        const path = contextPath(source);
        sources.add(path);
        if (path === 'package.json') {
          stage.root = true;
          stage.rootDir = stage.workdir;
        } else if (
          // A backend puts its own package.json in the place of the root one.
          path.endsWith('/package.json') &&
          target === './package.json' &&
          stage.workdir === stage.rootDir
        ) {
          stage.root = false;
        }
      }
    }
  }
  manifest ||= stage.root;
  return { sources: [...sources], manifest, rootWorkspace };
}

//-----------------------------------------------------------------------------
// yarn.lock and the root package.json
//-----------------------------------------------------------------------------

const unquote = (text) => text.replace(/^"(.*)"$/, '$1');

/**
 * Reads yarn.lock.
 *   metadata    the text of `__metadata`
 *   entries     descriptor -> { body, dependencies }
 *   workspaces  directory -> the entry of the workspace
 */
export function parseLock(text) {
  const entries = new Map();
  const workspaces = new Map();
  let metadata;
  for (const block of text.split(/\n\n+/)) {
    const [head, ...lines] = block
      .split('\n')
      .filter((line) => line && !line.startsWith('#'));
    if (!head) continue;
    if (!head.endsWith(':') || head.startsWith(' ')) {
      throw new Error(`yarn.lock has an unknown line: ${head}`);
    }
    const body = lines.join('\n');
    const key = unquote(head.slice(0, -1));
    if (key === '__metadata') {
      metadata = body;
      continue;
    }
    const dependencies = [];
    let section = '';
    for (const line of lines) {
      const [, indent, name, value] =
        line.match(/^( +)("[^"]+"|[^\s:"]+):\s*(.*)$/) ?? [];
      if (indent?.length === 2) section = name;
      else if (indent?.length === 4 && section === 'dependencies') {
        dependencies.push(`${unquote(name)}@${unquote(value)}`);
      }
    }
    // The key is not in the body: a new app can add a range to the key of a
    // package that an old app uses, and the old app stays the same.
    const entry = { key, body, dependencies };
    for (const descriptor of key.split(', ')) entries.set(descriptor, entry);
    const workspace = body.match(/^ {2}resolution: ".*@workspace:(.+)"$/m);
    if (workspace) workspaces.set(workspace[1], entry);
  }
  if (metadata === undefined || entries.size === 0) {
    throw new Error('yarn.lock has no entries');
  }
  return { metadata, entries, workspaces };
}

/** descriptor -> body, for each package that the workspaces install. */
export function lockClosure(lock, directories) {
  const closure = new Map();
  const todo = [];
  for (const directory of directories) {
    const entry = lock.workspaces.get(directory);
    // A new workspace is not in the old file.
    if (!entry) continue;
    closure.set(`workspace ${directory}`, entry.body);
    todo.push(...entry.dependencies);
  }
  while (todo.length > 0) {
    const descriptor = todo.pop();
    if (closure.has(descriptor)) continue;
    const entry = lock.entries.get(descriptor);
    if (!entry) throw new Error(`yarn.lock has no entry for ${descriptor}`);
    closure.set(descriptor, entry.body);
    todo.push(...entry.dependencies);
  }
  return closure;
}

/** The reason why the change to yarn.lock affects the workspaces, or ''. */
export function lockChange(oldLock, newLock, directories) {
  if (oldLock.metadata !== newLock.metadata) return 'the yarn.lock format';
  const before = lockClosure(oldLock, directories);
  const after = lockClosure(newLock, directories);
  const changed = [...new Set([...before.keys(), ...after.keys()])].filter(
    (key) => before.get(key) !== after.get(key),
  );
  return changed.length > 0 ? `yarn.lock: ${some(changed.sort())}` : '';
}

/** The reason why the change to the root package.json has an effect, or ''. */
export function manifestChange(before, after, rootWorkspace) {
  const changed = [
    ...new Set([...Object.keys(before), ...Object.keys(after)]),
  ].filter(
    (field) =>
      !NO_INSTALL_FIELDS.has(field) &&
      (rootWorkspace || !ROOT_WORKSPACE_FIELDS.has(field)) &&
      JSON.stringify(before[field]) !== JSON.stringify(after[field]),
  );
  return changed.length > 0
    ? `the root package.json: ${some(changed.sort())}`
    : '';
}

//-----------------------------------------------------------------------------
// The compose file
//-----------------------------------------------------------------------------

/** Runs `docker compose config` in the app directory. */
function compose(dir, args) {
  try {
    return execFileSync('docker', ['compose', ...args], {
      cwd: dir,
      env: { ...process.env, PWD: dir },
      encoding: 'utf8',
      maxBuffer: 64 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
  } catch {
    // The output of Docker can hold values from an env file, so it stays out
    // of the message.
    throw new Error('docker compose config failed');
  }
}

/** Reads the compose model of each profile other than `dev`. */
export function readCompose(root, app) {
  const dir = join(root, app);
  const file = COMPOSE_FILES.find((name) => existsSync(join(dir, name)));
  if (!file) throw new Error('there is no compose file');
  if (
    /^\s*(extends|include)\s*:/m.test(readFileSync(join(dir, file), 'utf8'))
  ) {
    throw new Error(`${file} reads a different compose file`);
  }
  const profiles = compose(dir, ['config', '--profiles'])
    .split('\n')
    .filter((name) => name && name !== 'dev')
    .flatMap((name) => ['--profile', name]);
  return JSON.parse(
    compose(dir, [
      ...profiles,
      'config',
      '--no-env-resolution',
      '--format',
      'json',
    ]),
  );
}

//-----------------------------------------------------------------------------
// The inputs of one app
//-----------------------------------------------------------------------------

/** The path from the root of the checkout, or undefined when it is outside. */
function inCheckout(root, path) {
  const rel = relative(root, path);
  return rel === '..' || rel.startsWith('../') || isAbsolute(rel)
    ? undefined
    : rel;
}

/** Stops when `prod:docker` uses a compose file that this script cannot see. */
function checkCommand(root, app) {
  const { scripts } = JSON.parse(
    readFileSync(join(root, app, 'package.json'), 'utf8'),
  );
  let text = scripts['prod:docker'];
  for (const script of text.match(/[\w./-]+\.sh\b/g) ?? []) {
    text += `\n${readFileSync(join(root, app, script), 'utf8')}`;
  }
  text = text.replace(/\\\n/g, ' ');
  if (!/docker compose/.test(text)) {
    throw new Error('prod:docker does not run docker compose');
  }
  if (/docker compose[^\n;|&]*\s(-f|--file|--project-directory)\b/.test(text)) {
    throw new Error('prod:docker names its own compose file');
  }
}

/** Reads the inputs of an app: paths, and one record for each dockerfile. */
export function readInputs(root, app, model = readCompose(root, app)) {
  checkCommand(root, app);
  const paths = new Set([app]);
  const images = [];
  const add = (path) => {
    const rel = path && inCheckout(root, path);
    if (rel !== undefined && rel !== '' && path) paths.add(rel);
    // The checkout itself is an input: each change selects the app.
    else if (rel === '') paths.add('');
  };

  const services = Object.values(model.services ?? {});
  if (services.length === 0) throw new Error('compose has no service');
  for (const service of services) {
    for (const volume of service.volumes ?? []) {
      if (volume.type === 'bind') add(volume.source);
    }
    for (const file of service.env_file ?? []) add(file.path ?? file);
    if (!service.build) continue;

    const { context, dockerfile, dockerfile_inline: inline } = service.build;
    const base = isAbsolute(context) ? inCheckout(root, context) : undefined;
    if (base === undefined) {
      throw new Error('a build context is not in the checkout');
    }
    for (const extra of Object.values(
      service.build.additional_contexts ?? {},
    )) {
      if (/^[a-z-]+:/.test(extra)) continue;
      add(isAbsolute(extra) ? extra : join(root, app, extra));
    }
    const file = join(context, dockerfile ?? 'Dockerfile');
    if (!inline) {
      add(file);
      add(`${file}.dockerignore`);
    }
    add(join(context, '.dockerignore'));

    const image = parseDockerfile(inline ?? readFileSync(file, 'utf8'));
    image.sources = image.sources.map((source) =>
      posix.join(base, source).replace(/^\.$/, ''),
    );
    image.lock = image.sources.includes('yarn.lock');
    images.push(image);
    for (const source of image.sources) {
      if (source !== 'yarn.lock' && source !== 'package.json') {
        paths.add(source);
      }
    }
  }
  for (const item of [
    ...Object.values(model.configs ?? {}),
    ...Object.values(model.secrets ?? {}),
  ]) {
    add(item.file);
  }
  return { paths: [...paths], images };
}

/** The reasons to build an app. An empty list means: skip the app. */
export function reasons({ app, changed, inputs, locks, manifests }) {
  const found = [];
  const own = changed.filter((path) => covers(app, path));
  if (own.length > 0) found.push(some(own));
  // The inputs come from files in the app directory, so a change there is
  // already a reason, and the script does not need to read them.
  if (found.length > 0) return found;

  const { paths, images } = inputs();
  const outside = changed.filter((path) =>
    paths.some((input) => covers(input, path)),
  );
  if (outside.length > 0) found.push(some(outside));

  for (const image of images) {
    if (image.manifest && changed.includes('package.json')) {
      const [before, after] = manifests();
      found.push(manifestChange(before, after, image.rootWorkspace));
    }
    if (image.lock && changed.includes('yarn.lock')) {
      const [before, after] = locks();
      const directories = [...after.workspaces.keys()].filter((directory) =>
        directory === '.'
          ? image.rootWorkspace
          : image.sources.some(
              (source) =>
                covers(source, directory) ||
                source === `${directory}/package.json`,
            ),
      );
      if (directories.length === 0) {
        throw new Error('the dockerfile copies yarn.lock and no workspace');
      }
      found.push(lockChange(before, after, directories));
    }
  }
  return [...new Set(found)].filter(Boolean);
}

//-----------------------------------------------------------------------------
// The command
//-----------------------------------------------------------------------------

/** Runs `make` one time and keeps the result. */
const once = (make) => {
  let value;
  return () => {
    value ??= make();
    return value;
  };
};

function main() {
  const [flag, since, ...others] = process.argv.slice(2);
  if (flag !== '--since' || !since || since.startsWith('-') || others.length) {
    throw new Error('usage: select-apps.mjs --since <sha>');
  }
  const root = realpathSync(process.cwd());
  const git = (...args) =>
    execFileSync('git', args, {
      cwd: root,
      encoding: 'utf8',
      maxBuffer: 256 * 1024 * 1024,
      stdio: ['ignore', 'pipe', 'ignore'],
    });

  let commit;
  try {
    commit = git(
      'rev-parse',
      '--verify',
      '--end-of-options',
      `${since}^{commit}`,
    ).trim();
  } catch {
    throw new Error(`the commit ${since} is not in the repository`);
  }
  // --no-renames gives the old path and the new path of a file that moved.
  // The comparison is with the files on disk: those are the ones Docker uses.
  const changed = git('diff', '--name-only', '--no-renames', '-z', commit, '--')
    .split('\0')
    .filter(Boolean);
  const versions = (path, parse) =>
    once(() => [
      parse(git('show', `${commit}:${path}`)),
      parse(readFileSync(join(root, path), 'utf8')),
    ]);
  const locks = versions('yarn.lock', parseLock);
  const manifests = versions('package.json', JSON.parse);

  const output = [];
  for (const line of readFileSync(0, 'utf8').split('\n').filter(Boolean)) {
    const [, app, name] = line.match(/^(\S+) (\S+)$/) ?? [];
    if (!app) throw new Error(`unknown input line: ${line}`);
    let why;
    try {
      why = reasons({
        app,
        changed,
        inputs: () => readInputs(root, app),
        locks,
        manifests,
      });
    } catch (error) {
      why = [`cannot find its inputs: ${error.message}`];
    }
    output.push(
      why.length > 0
        ? `build\t${name}\t${why.join('; ').replace(/\s+/g, ' ')}`
        : `skip\t${name}`,
    );
  }
  console.log(output.join('\n'));
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  try {
    main();
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
