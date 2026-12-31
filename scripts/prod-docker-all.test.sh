#!/usr/bin/env bash
# prod-docker-all.test.sh: tests prod-docker-all.sh and log.sh with a fake
# checkout and a yarn shim. It starts no container.
#
# Where: your own computer or a webserver, from any directory.
# When:  after a change to prod-docker-all.sh or log.sh.
# Why:   a failed workspace must not stop the others (REQ-SERVER-018). The
#        build output is at debug, and a failure shows its context at error
#        (REQ-SERVER-019). With --since, an app is skipped only when
#        select-apps.mjs says so (REQ-DEPLOY-008). select-apps.test.mjs tests
#        the selection itself.
#
# Usage: bash scripts/prod-docker-all.test.sh   (exit 0 when every check passes)
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
fail=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi; }

# The fake checkout. apps/a depends on apps/b, so b runs first although the
# list has a first. seanscards and apps/c (no prod:docker) do not run.
mkdir -p "$t/repo/scripts" "$t/bin"
cp -r "$here/prod-docker-all.sh" "$here/log.sh" "$here/no-build" "$t/repo/scripts/"
for w in a b c seanscards; do
    mkdir -p "$t/repo/apps/$w"
    if [ "$w" = c ]; then echo '{}'; else echo '{"scripts":{"prod:docker":"x"}}'; fi > "$t/repo/apps/$w/package.json"
done
echo '{"scripts":{"prod:docker":"x"}}' > "$t/repo/package.json"

# The yarn shim. `workspace <name> run prod:docker` records the name, prints
# 40 lines of build output, and fails when the name is in $FAIL.
cat > "$t/bin/yarn" << EOF
#!/bin/sh
if [ "\$1" = workspaces ]; then
    printf '%s\n' \\
        '{"location":".","name":"root","workspaceDependencies":[]}' \\
        '{"location":"apps/a","name":"a","workspaceDependencies":["apps/b"]}' \\
        '{"location":"apps/b","name":"b","workspaceDependencies":[]}' \\
        '{"location":"apps/c","name":"c","workspaceDependencies":[]}' \\
        '{"location":"apps/seanscards","name":"seanscards","workspaceDependencies":[]}'
    exit 0
fi
build=
# The app starts with no build: its docker is scripts/no-build/docker.
case "\$(command -v docker)" in "$t"/repo/scripts/no-build/docker) build=:no-build ;; esac
echo "\$2\$build" >> "$t/calls"
i=1; while [ "\$i" -le 40 ]; do echo "build \$2 line \$i"; i=\$((i + 1)); done
case " \$FAIL " in *" \$2\$build "*) exit 1 ;; esac
EOF
# The real docker of the test: it prints its arguments.
printf '#!/bin/sh\nprintf "[%%s]" "$@"\n' > "$t/bin/docker"
chmod +x "$t/bin/yarn" "$t/bin/docker"

# LOG_PREFIX=yes is the decision that log.sh makes under systemd.
run() { : > "$t/calls"; LOG_PREFIX=yes FAIL="$1" PATH="$t/bin:$PATH" "$t/repo/scripts/prod-docker-all.sh" "${@:2}" > "$t/out" 2>&1; }

# What `journalctl -p <max>` shows. journald reads the <N> prefix and removes
# it. A line with no prefix is at info (6).
journal() {
    awk -v max="$1" '{ p = 6; if ($0 ~ /^<[0-7]>/) { p = substr($0, 2, 1); $0 = substr($0, 4) } if (p + 0 <= max + 0) print }' "$t/out"
}

echo "prod-docker-all.sh"
run "b"; rc=$?
check "the first workspace fails, the second still runs" '[ "$(tr "\n" " " < "$t/calls")" = "b a " ]'
check "a failure exits 1" '[ "$rc" = 1 ]'
check "one line for each failed workspace" \
    '[ "$(grep -c FAILED "$t/out")" = 1 ] && grep -q "FAILED b" "$t/out"'
check "-p info shows the app that started and the failure, and no build output" \
    'journal 6 | grep -qx "\[prod-docker-all\] a started" && journal 6 | grep -q "FAILED b" \
     && [ "$(journal 6 | grep -c "^build ")" = 0 ]'
check "-p debug also shows the build output of each app" \
    '[ "$(journal 7 | grep -c "^build a line")" = 40 ] && [ "$(journal 7 | grep -c "^build b line")" = 40 ]'
check "a failure shows the last 30 lines of its output at error" \
    '[ "$(journal 3 | grep -c "| build b line")" = 30 ] && journal 3 | grep -q "| build b line 11$" \
     && ! journal 3 | grep -q "| build b line 10$" && ! journal 3 | grep -q "build a line"'
run ""; rc=$?
check "no failure exits 0" '[ "$rc" = 0 ] && ! grep -q FAILED "$t/out"'

# A fake select-apps.mjs. It keeps its arguments and its stdin, prints $1 and
# exits with $2.
answer() {
    printf '%s' "$1" > "$t/answer"
    cat > "$t/repo/scripts/select-apps.mjs" << EOF
import { readFileSync, writeFileSync } from 'node:fs';
writeFileSync('$t/asked', process.argv.slice(2).join(' ') + '\n' + readFileSync(0, 'utf8'));
process.stdout.write(readFileSync('$t/answer', 'utf8'));
process.exit($2);
EOF
}
calls() { tr "\n" " " < "$t/calls"; }

echo "prod-docker-all.sh --since"
answer $'skip\tb\nbuild\ta\tapps/a/x changed\n' 0
run "" --since 0123456789; rc=$?
check "an app with no change starts with no build" '[ "$rc" = 0 ] && [ "$(calls)" = "b:no-build a " ]'
check "select-apps.mjs gets the commit, and the directory and the name of each app" \
    '[ "$(cat "$t/asked")" = "$(printf "%s\n" "--since 0123456789" "apps/b b" "apps/a a")" ]'
check "-p info names the app that is not built, and the reason for the selected app" \
    'journal 6 | grep -qx "\[prod-docker-all\] not built, no change since 0123456: b" \
     && journal 6 | grep -qx "\[prod-docker-all\] a selected: apps/a/x changed"'
answer $'skip\tb\n' 0
run "" --since 0123456789
check "an app with no answer is built" '[ "$(calls)" = "b:no-build a " ]'
answer $'skip\ta\nskip\tb\n' 0
run "" --since 0123456789; rc=$?
check "no changed app is a success" '[ "$rc" = 0 ] && [ "$(calls)" = "b:no-build a:no-build " ]'
run "b:no-build" --since 0123456789; rc=$?
check "an app that cannot start with its image is built" \
    '[ "$rc" = 0 ] && [ "$(calls)" = "b:no-build b a:no-build " ] && journal 6 | grep -qx "\[prod-docker-all\] b started"'
run "b:no-build b" --since 0123456789; rc=$?
check "when the build fails too, the exit is 1 and the other apps start" \
    '[ "$rc" = 1 ] && [ "$(calls)" = "b:no-build b a:no-build " ] && grep -q "FAILED b" "$t/out"'
answer $'skip\ta\nskip\tb\n' 1
run "" --since 0123456789; rc=$?
check "an error in the selection runs every app, with a warning" \
    '[ "$rc" = 0 ] && [ "$(calls)" = "b a " ] && journal 4 | grep -q "every app is built"'
answer "" 0
run "" --since 0123456789
check "an empty answer runs every app" '[ "$(calls)" = "b a " ]'
run "" --sinc x; rc=$?
check "an unknown argument exits 2 and runs nothing" '[ "$rc" = 2 ] && [ -z "$(calls)" ]'

echo "no-build/docker"
got="$(PATH="$t/repo/scripts/no-build:$t/bin:$PATH" docker compose --profile prod up --build --detach "a b")"
check "it replaces --build, and keeps each other argument" \
    '[ "$got" = "[compose][--profile][prod][up][--no-build][--detach][a b]" ]'
exit "$fail"
