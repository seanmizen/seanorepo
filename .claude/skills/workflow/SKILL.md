---
name: workflow
description: The seanorepo ticket workflow - creating a GitHub issue, starting work on one, opening and merging a PR, resolving a merge conflict. Use whenever you create an issue, branch for a ticket, commit, open a PR, or merge in seanmizen/seanorepo.
---

# seanorepo ticket workflow

Repo: `seanmizen/seanorepo`. Every change has an issue. One issue = one branch
= one PR, squash-merged.

```
backlog -> ready -> in-progress -> in-review -> merged (the issue auto-closes)
```

The labels track the state. Keep at most 3-5 issues `in-progress` at once, so
parallel agents do not conflict.

## Before you post

The repo is public. Before `gh issue create`, `gh pr create` or a comment,
check the body:

```bash
scripts/privacy-check.sh --stdin < body.md
```

Exit 1 gives the line numbers that look like home details (a Wi-Fi name, a
MAC address, a tablet id, precise coordinates, a flat number). Remove them,
then post. The same script runs on each commit (`.husky/pre-commit`) and on
each PR in CI.

## 1. Create an issue

Match the form in `.github/ISSUE_TEMPLATE/`: `feature.yml`, `bug.yml` or
`chore.yml`. From the CLI, give the body the same fields:

- **Context** (feature, chore), or **Steps to Reproduce + Expected + Actual** (bug)
- **Acceptance Criteria** - a checklist of done conditions
- **Files Likely Touched**
- **Priority** - `P0` to `P3`

```bash
gh issue create --repo seanmizen/seanorepo --title "{type}: {summary}" \
  --body-file body.md --label backlog
```

Ready to work now: `--add-label ready --remove-label backlog`.

## 2. Start work

```bash
gh issue edit {n} --repo seanmizen/seanorepo --add-label in-progress --remove-label ready
git fetch origin
git worktree add -b SEAN-{n}/{short-description} ../seanorepo-{n} origin/main
```

- Branch: lowercase, hyphenated, at most 5 words, e.g. `SEAN-42/fix-hover-flicker`.
- Work in the worktree. Never edit the `main` checkout.
- A worktree has no `node_modules`, and the commit hook needs it. Run
  `yarn install` in the worktree. The global Yarn cache makes it take about
  40 s. `nmMode: hardlinks-global` in `.yarnrc.yml` makes the `node_modules`
  files hard links into the global Yarn store, so the install adds almost no
  disk use. Never symlink `node_modules` from the main checkout: a tool that
  deletes through the link (for example `next dev` when it cleans `.next`)
  then deletes files in the main checkout.
- Read the acceptance criteria before writing code. For out-of-scope work you
  find, create a new issue. Do not do it on this branch.

## 3. Commit and open the PR

1. `yarn fix` from the root, and `tsc --noEmit` in every TypeScript backend you
   touched. Fix everything.
2. Commit: `[SEAN-{n}] {type}: {description}`. Types: `feat fix chore docs
   refactor test style perf ci`. Never `--no-verify`.
3. Push and open the PR:

```bash
git push -u origin SEAN-{n}/{short-description}
gh pr create --repo seanmizen/seanorepo --title "[SEAN-{n}] {type}: {description}" \
  --body "Closes #{n}

## Summary
- ...

## Test plan
- [ ] ..."
gh issue edit {n} --repo seanmizen/seanorepo --add-label in-review --remove-label in-progress
```

## 4. Merge

This is a personal repo, with no human review gate. Check the diff against the
acceptance criteria, then squash-merge your own PR:

```bash
gh pr merge {pr} --repo seanmizen/seanorepo --squash --delete-branch \
  --subject "[SEAN-{n}] {type}: {description} (#{pr})"
```

Then remove the worktree (`git worktree remove --force ../seanorepo-{n}`) and
its local branch.

## Merge conflicts

1. `git status` names the conflicting files.
2. Keep **both** sides' intent. Never discard the other branch's change.
3. `git add` the files, then `git rebase --continue` (or `git merge --continue`).
4. If you cannot tell what the other branch meant, comment on the PR and stop.
   Never force-push over someone else's work.

## Labels and board

- Priority: `P0` `P1` `P2` `P3`.
- State: `idea` `backlog` `ready` `in-progress` `in-review`.
- Type: `bug` `enhancement` `chore` `infra` `docs` `ci` `regression`.
- Project: `seanmizen.com` `carolinemizen.art` `planning-poker` `seanscards`
  `converter` `voxel` `swindowzig` `tty-dashboard`.
- Board: https://github.com/users/seanmizen/projects/1/views/1

To hand an issue to a background worker agent, use the `dispatch` skill.
