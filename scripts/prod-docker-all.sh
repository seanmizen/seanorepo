#!/usr/bin/env bash
# prod-docker-all.sh: runs `prod:docker` in each workspace that has that script.
#
# Usage: yarn prod:docker                  every app
#        yarn prod:docker --since <sha>    only the apps that changed since <sha>
#
# Where: the root of the checkout, through `yarn prod:docker`. deploy.sh runs
#        it on a webserver. You can run it on your own computer.
# When:  at each deploy, and each time you run `yarn prod:docker`.
# Why:   `yarn workspaces foreach` stops at the first workspace that fails. A
#        failed app must not stop the other apps (REQ-SERVER-018), and
#        `yarn prod:docker` stays the one command for a deploy (REQ-DEPLOY-004).
#
# The order is the order of `foreach -At`: the workspace list order, with each
# workspace after the workspaces in its `dependencies`. seanscards is not run.
# At the end the script prints one line for each failed workspace and exits 1.
#
# With `--since`, scripts/select-apps.mjs decides which apps changed
# (REQ-DEPLOY-008). When it fails, or gives no answer for an app, the script
# builds the app. The log has the reason for each app that it builds, and names
# each app that it does not build. Such an app still runs its prod:docker, with
# no build (scripts/no-build/docker), so it gets a changed secret file. When
# that fails, for example with no image, the script builds the app.
#
# The build output of each workspace is at debug, and its last 30 lines are at
# error when it fails (run_quiet, REQ-SERVER-019). Each app that started gets
# one info line.
set -uo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=log.sh
. scripts/log.sh

since=""
case "$#:${1:-}" in
    0:) ;;
    2:--since) since="$2" ;;
    *) log_err "unknown arguments '$*' (only --since <sha> is accepted)"; exit 2 ;;
esac

# One line `<directory> <name>` for each app.
order="$(yarn workspaces list --json --verbose | node -e '
const fs = require("node:fs");
const all = fs.readFileSync(0, "utf8").trim().split("\n").map((l) => JSON.parse(l));
const has = (w) => w.location !== "." && w.name !== "seanscards" &&
  JSON.parse(fs.readFileSync(`${w.location}/package.json`, "utf8")).scripts?.["prod:docker"];
let todo = all.filter(has);
const done = new Set();
while (todo.length) {
  const next = todo.find((w) => w.workspaceDependencies.every((d) => done.has(d) || !todo.some((t) => t.location === d)));
  if (!next) throw new Error(`dependency cycle: ${todo.map((w) => w.name)}`);
  console.log(`${next.location} ${next.name}`);
  done.add(next.location);
  todo = todo.filter((w) => w !== next);
}
')" || { log_err "could not read the workspace list"; exit 1; }

selection=""
if [ -n "$since" ]; then
    if ! selection="$(node scripts/select-apps.mjs --since "$since" <<< "$order" 2>&1)"; then
        log_warn "cannot find the apps that changed, so every app is built: $selection"
        selection=""
    fi
fi

failed=""
skipped=""
for ws in $(cut -d' ' -f2 <<< "$order"); do
    if [ -n "$selection" ]; then
        answer="$(awk -F'\t' -v ws="$ws" '$2 == ws { print $1 "\t" $3 }' <<< "$selection")"
        if [ "$answer" = "skip"$'\t' ]; then
            if PATH="$PWD/scripts/no-build:$PATH" run_quiet yarn workspace "$ws" run prod:docker; then
                skipped="$skipped $ws"
                continue
            fi
            log_warn "$ws did not start with the image that it has, so it is built"
        else
            reason="${answer#*$'\t'}"
            log_info "$ws selected: ${reason:-select-apps.mjs gave no answer}"
        fi
    fi
    if run_quiet yarn workspace "$ws" run prod:docker; then
        log_info "$ws started"
    else
        failed="$failed $ws"
    fi
done

[ -z "$skipped" ] || log_info "not built, no change since ${since:0:7}:$skipped"
for ws in $failed; do
    log_err "FAILED $ws"
done
[ -z "$failed" ]
