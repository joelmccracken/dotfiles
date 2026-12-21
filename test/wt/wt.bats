#!/usr/bin/env bats
#
# Acceptance tests for `wt`. Each one encodes a specific way git-wt failed in
# ~/obsidian/ctsa; together they are the reason the tool exists.
#
#   nix run nixpkgs#bats -- test/wt/

bats_require_minimum_version 1.5.0   # for `run --separate-stderr`

load helper

setup()    { setup_fixture; }
teardown() { teardown_fixture; }

# ---------------------------------------------------------------- 1. upstream

@test "co on a remote-only branch creates the local branch and sets upstream" {
  make_root
  # make it genuinely remote-only; a bare clone would otherwise have it locally
  git --git-dir="$ROOT/.worktrees_git" branch -D feature-flat
  run "$WT" co feature-flat
  [ "$status" -eq 0 ]

  branch_exists feature-flat
  [ "$(upstream_of feature-flat)" = "origin/feature-flat" ]
}

# ---------------------------------------------------------------- 2. no DWIM

@test "help prints usage and creates no branch" {
  make_root
  run "$WT" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"usage:"* ]]

  run branch_exists help
  [ "$status" -ne 0 ]
  [ ! -e "$ROOT/help" ]
}

@test "an unrecognised command fails and creates no branch" {
  make_root
  run "$WT" definitely-not-a-verb
  [ "$status" -ne 0 ]

  run branch_exists definitely-not-a-verb
  [ "$status" -ne 0 ]
  [ ! -e "$ROOT/definitely-not-a-verb" ]
}

# ---------------------------------------------------------------- 3. templates

@test "a template lands regardless of which worktree wt is invoked from" {
  make_root
  seed_template "$ROOT/__wt" .envrc.private "SECRET=1"

  # A worktree that does NOT itself have the file ...
  "$WT" co feature-flat >/dev/null
  rm -f "$ROOT/trees/feature-flat/.envrc.private"

  # ... is where we invoke from. git-wt copied from here and so produced nothing.
  cd "$ROOT/trees/feature-flat"
  run "$WT" new from-elsewhere
  [ "$status" -eq 0 ]

  [ -f "$ROOT/trees/from-elsewhere/.envrc.private" ]
  [ "$(cat "$ROOT/trees/from-elsewhere/.envrc.private")" = "SECRET=1" ]
}

# ---------------------------------------------------------------- 4. flattening

@test "a slashed branch gives a flat directory with the branch name unchanged" {
  make_root
  run --separate-stderr "$WT" co jnm/feature-slashed
  [ "$status" -eq 0 ]

  [ -d "$ROOT/trees/jnm_feature-slashed" ]
  [ ! -e "$ROOT/jnm" ]
  [ "$(git -C "$ROOT/trees/jnm_feature-slashed" branch --show-current)" = "jnm/feature-slashed" ]
  [ "$output" = "$ROOT/trees/jnm_feature-slashed" ]
}

@test "an explicit directory argument overrides the flattened name" {
  make_root
  run "$WT" co jnm/feature-slashed short
  [ "$status" -eq 0 ]

  [ -d "$ROOT/trees/short" ]
  [ "$(git -C "$ROOT/trees/short" branch --show-current)" = "jnm/feature-slashed" ]
}

# ---------------------------------------------------------------- 5. rm/branch

@test "rm keeps the branch; rm --branch deletes it" {
  make_root
  "$WT" co feature-flat >/dev/null

  run "$WT" rm feature-flat
  [ "$status" -eq 0 ]
  [ ! -d "$ROOT/trees/feature-flat" ]
  branch_exists feature-flat

  "$WT" co feature-flat >/dev/null
  run "$WT" rm feature-flat --branch
  [ "$status" -eq 0 ]
  run branch_exists feature-flat
  [ "$status" -ne 0 ]
}

@test "rm refuses a dirty worktree without --force" {
  make_root
  "$WT" co feature-flat >/dev/null
  echo dirt > "$ROOT/trees/feature-flat/untracked-dirt"

  run "$WT" rm feature-flat
  [ "$status" -ne 0 ]
  [ -d "$ROOT/trees/feature-flat" ]
}

# ---------------------------------------------------------------- 6. prunable

@test "rm accepts an entry whose directory was deleted by hand" {
  make_root
  "$WT" co feature-flat >/dev/null
  rm -rf "$ROOT/trees/feature-flat"

  run "$WT" rm feature-flat
  [ "$status" -eq 0 ]

  # the registration is gone ...
  run git --git-dir="$ROOT/.worktrees_git" worktree list --porcelain
  [[ "$output" != *"feature-flat"* ]]
  # ... and the branch survived, because --branch was not passed
  branch_exists feature-flat
}

# ---------------------------------------------------------------- 7. upstream policy

@test "a missing upstream is repaired by co" {
  make_root
  # a bare clone leaves every local branch untracked -- the ctsa situation
  [ -z "$(upstream_of feature-flat)" ]

  run "$WT" co feature-flat
  [ "$status" -eq 0 ]
  [ "$(upstream_of feature-flat)" = "origin/feature-flat" ]
}

@test "a wrong upstream is reported by ls and left alone" {
  make_root
  "$WT" co feature-flat >/dev/null
  git --git-dir="$ROOT/.worktrees_git" branch --set-upstream-to=origin/main feature-flat

  run "$WT" ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"WRONG UPSTREAM"* ]]

  # ls must not have silently repaired it
  [ "$(upstream_of feature-flat)" = "origin/main" ]
}

# ---------------------------------------------------------------- layering

@test "hooks run from the root's __wt/hooks" {
  make_root
  seed_hook "$ROOT/__wt/hooks" post-create 'echo ran >> "$WT_DIR/hook-order"'

  run "$WT" new hooked
  [ "$status" -eq 0 ]
  [ "$(cat "$ROOT/trees/hooked/hook-order")" = "ran" ]
}

@test "an absent hooks directory is not an error" {
  make_root
  rm -rf "$ROOT/__wt/hooks"
  run "$WT" new no-hooks
  [ "$status" -eq 0 ]
  [ -d "$ROOT/trees/no-hooks" ]
}

# ---------------------------------------------------------------- tooling repo

@test "clone seeds tooling_git from the shared tooling repo" {
  make_root
  # content from the tooling repo's default branch lands in the root
  [ -f "$ROOT/TOOLING.md" ]
  run wt_at "$ROOT" tgit log --oneline
  [ "$status" -eq 0 ]
  [[ "$output" == *"tooling base"* ]]
}

@test "the tooling repo tracks __wt/hooks but never __wt/templates" {
  make_root
  seed_hook "$ROOT/__wt/hooks" post-create 'true'
  seed_template "$ROOT/__wt" .envrc.private "SECRET=1"

  # -uall: git collapses untracked directories to `?? __wt/` otherwise
  run wt_at "$ROOT" tgit status --porcelain -uall
  [ "$status" -eq 0 ]
  [[ "$output" == *"__wt/hooks/post-create"* ]]
  [[ "$output" != *"templates"* ]]

  # and -A cannot drag the credential in
  wt_at "$ROOT" tgit add -A
  run wt_at "$ROOT" tgit diff --cached --name-only
  [[ "$output" != *".envrc.private"* ]]
}

@test "an unreachable tooling repo still yields a usable root" {
  export WT_TOOLING_REPO="$FIXTURE/no-such-repo.git"
  make_root
  [ -d "$ROOT/.tooling_git" ]
  run wt_at "$ROOT" tgit status --porcelain
  [ "$status" -eq 0 ]
}

# ---------------------------------------------------------------- new vs co

@test "new refuses a branch that already exists on origin" {
  make_root
  run "$WT" new feature-flat
  [ "$status" -ne 0 ]
  [[ "$output" == *"co feature-flat"* ]]
}

@test "co refuses a branch that does not exist" {
  make_root
  run "$WT" co no-such-branch
  [ "$status" -ne 0 ]
  [[ "$output" == *"new no-such-branch"* ]]
}

# ---------------------------------------------------------------- apply

@test "apply --dry-run reports drift without writing" {
  make_root
  "$WT" co feature-flat >/dev/null
  seed_template "$ROOT/__wt" late.txt "added-later"

  run "$WT" apply --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"missing"* ]]
  [ ! -e "$ROOT/trees/feature-flat/late.txt" ]

  run "$WT" apply
  [ "$status" -eq 0 ]
  [ "$(cat "$ROOT/trees/feature-flat/late.txt")" = "added-later" ]
}

# ---------------------------------------------------------------- new & upstream

@test "new leaves upstream unset rather than pointing at the start point" {
  make_root
  run "$WT" new brand-new
  [ "$status" -eq 0 ]
  # git would otherwise track origin/main, so a bare `git push` would target main
  [ -z "$(upstream_of brand-new)" ]
}

@test "clone sets push.autoSetupRemote so the first push wires the upstream" {
  make_root
  [ "$(git --git-dir="$ROOT/.worktrees_git" config --get push.autoSetupRemote)" = true ]

  "$WT" new brand-new >/dev/null
  git -C "$ROOT/trees/brand-new" push -q
  [ "$(upstream_of brand-new)" = "origin/brand-new" ]
}

@test "clone sets remote.pushDefault so magit's P p has a target" {
  make_root
  [ "$(git --git-dir="$ROOT/.worktrees_git" config --get remote.pushDefault)" = origin ]
}

@test "ls falls back to the push-remote when there is no upstream" {
  make_root
  "$WT" new pushonly >/dev/null
  # an EXPLICIT push, as magit's P p does -- push.autoSetupRemote does not fire
  git -C "$ROOT/trees/pushonly" push -q origin pushonly
  [ -z "$(upstream_of pushonly)" ]

  run --separate-stderr "$WT" ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"origin/pushonly (push)"* ]]
  [[ "$output" == *"counted against push-remote"* ]]
}

@test "ls columns stay aligned when names exceed the column width" {
  make_root
  "$WT" co jnm/feature-slashed >/dev/null
  "$WT" new a-very-long-branch-name-that-exceeds-the-column-width-by-a-lot >/dev/null

  run --separate-stderr "$WT" ls
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]            # header + 3 worktrees, no notes expected

  # with no notes, every line is exactly the same width
  local len=${#lines[0]} i
  for ((i = 1; i < ${#lines[@]}; i++)); do
    [ "${#lines[i]}" -eq "$len" ]
  done

  # and the over-long name was cut rather than allowed to shove the columns
  [[ "$output" == *"..."* ]]
}

# ---------------------------------------------------------------- adopt

@test "adopt builds a usable root and leaves the source clone intact" {
  make_source_clone

  run --separate-stderr wt_at "$FIXTURE" adopt "$FIXTURE/myclone" adopted
  [ "$status" -eq 0 ]
  [ "$output" = "$FIXTURE/adopted/trees/main" ]

  [ "$(git --git-dir="$FIXTURE/adopted/.worktrees_git" rev-parse --is-bare-repository)" = true ]
  [ "$(git -C "$FIXTURE/adopted/trees/main" branch --show-current)" = main ]
  [ -d "$FIXTURE/adopted/__wt/templates" ]
  [ -d "$FIXTURE/adopted/__wt/hooks" ]

  # the source is the whole point of adopt over clone: it must survive
  [ "$(git -C "$FIXTURE/myclone" rev-parse --is-bare-repository)" = false ]
  [ "$(git -C "$FIXTURE/myclone" branch --show-current)" = main ]
  git -C "$FIXTURE/myclone" status >/dev/null
}

@test "adopt needs no network: it works with the origin deleted" {
  make_source_clone
  local head
  head=$(git -C "$FIXTURE/myclone" rev-parse HEAD)
  rm -rf "$FIXTURE/origin.git"

  run wt_at "$FIXTURE" adopt "$FIXTURE/myclone" adopted
  [ "$status" -eq 0 ]
  [ "$(git -C "$FIXTURE/adopted/trees/main" rev-parse HEAD)" = "$head" ]
}

@test "adopt drops worktree registrations inherited from the source" {
  make_source_clone
  git -C "$FIXTURE/myclone" worktree add -q "$FIXTURE/srcwt" -b srcbranch

  run wt_at "$FIXTURE" adopt "$FIXTURE/myclone" adopted
  [ "$status" -eq 0 ]

  run git --git-dir="$FIXTURE/adopted/.worktrees_git" worktree list --porcelain
  [[ "$output" == *"$FIXTURE/adopted/trees/main"* ]]
  [[ "$output" != *"$FIXTURE/srcwt"* ]]
}

@test "adopt preserves branch upstream configuration" {
  make_source_clone
  git -C "$FIXTURE/myclone" branch --set-upstream-to=origin/main main

  run wt_at "$FIXTURE" adopt "$FIXTURE/myclone" adopted
  [ "$status" -eq 0 ]
  [ "$(git --git-dir="$FIXTURE/adopted/.worktrees_git" \
         rev-parse --abbrev-ref --symbolic-full-name 'main@{upstream}')" = "origin/main" ]
}

@test "adopt refuses a directory that is not a clone" {
  mkdir -p "$FIXTURE/notaclone"

  run wt_at "$FIXTURE" adopt "$FIXTURE/notaclone" x
  [ "$status" -ne 0 ]
  [[ "$output" == *"no .git"* ]]
  [ ! -e "$FIXTURE/x" ]
}

@test "adopt refuses a wt root (it has no .git to adopt)" {
  make_root

  run wt_at "$FIXTURE" adopt "$ROOT" x
  [ "$status" -ne 0 ]
  [[ "$output" == *"no .git"* ]]
  [ ! -e "$FIXTURE/x" ]
}

# Still reachable for a legacy bare-.git layout -- the shape every root had
# before worktrees_git, and the shape ~/obsidian/ctsa still has.
@test "adopt refuses a directory whose .git is bare" {
  mkdir -p "$FIXTURE/legacy"
  git init -q --bare "$FIXTURE/legacy/.git"

  run wt_at "$FIXTURE" adopt "$FIXTURE/legacy" x
  [ "$status" -ne 0 ]
  [[ "$output" == *"bare"* ]]
  [ ! -e "$FIXTURE/x" ]
}

@test "adopt refuses a non-empty target" {
  make_source_clone
  mkdir -p "$FIXTURE/occupied"
  touch "$FIXTURE/occupied/something"

  run wt_at "$FIXTURE" adopt "$FIXTURE/myclone" occupied
  [ "$status" -ne 0 ]
  [[ "$output" == *"not empty"* ]]
}

# adopt has no default name. Deriving one from the source's basename would
# target the source itself in the common case (you adopt a sibling), and the
# resulting "is not empty" error reads as though the fix were to delete it.
@test "adopt requires an explicit root name" {
  make_source_clone

  run wt_at "$FIXTURE" adopt "$FIXTURE/myclone"
  [ "$status" -ne 0 ]
  [[ "$output" == *"explicit root name"* ]]

  # nothing built, source untouched
  [ ! -e "$FIXTURE/myclone/.git/worktrees" ]
  [ "$(git -C "$FIXTURE/myclone" rev-parse --is-bare-repository)" = false ]
  git -C "$FIXTURE/myclone" status >/dev/null
}

# ---------------------------------------------------------------- repair

@test "repair fixes worktree pointers after the root is copied" {
  make_root
  "$WT" co feature-flat >/dev/null
  cp -a "$ROOT" "$FIXTURE/copy"

  # a plain copy leaves BOTH ends pointing at the original, so git run inside
  # the copy drives the original repository
  [[ "$(cat "$FIXTURE/copy/trees/feature-flat/.git")" == *"$ROOT/.worktrees_git"* ]]
  [ "$(git -C "$FIXTURE/copy/trees/feature-flat" rev-parse --git-common-dir)" = "$ROOT/.worktrees_git" ]

  run wt_at "$FIXTURE/copy/trees/main" repair
  [ "$status" -eq 0 ]

  [[ "$(cat "$FIXTURE/copy/trees/feature-flat/.git")" == *"$FIXTURE/copy/.worktrees_git"* ]]
  [ "$(git -C "$FIXTURE/copy/trees/feature-flat" rev-parse --git-common-dir)" = "$FIXTURE/copy/.worktrees_git" ]
  git --git-dir="$FIXTURE/copy/.worktrees_git" worktree list --porcelain | grep -q "$FIXTURE/copy/trees/feature-flat"

  # and the original is untouched
  [[ "$(cat "$ROOT/trees/feature-flat/.git")" == *"$ROOT/.worktrees_git"* ]]
  [ "$(git -C "$ROOT/trees/feature-flat" rev-parse --git-common-dir)" = "$ROOT/.worktrees_git" ]
}

@test "repair skips __wt and reports when there is nothing to do" {
  make_root
  mkdir -p "$ROOT/__wt/templates"
  run wt_at "$ROOT/trees/main" repair
  [ "$status" -eq 0 ]
  [ -d "$ROOT/__wt/templates" ]
}

# ---------------------------------------------------------------- rm process guard

@test "rm refuses while a process is running inside the worktree" {
  [ -e /proc/self/cwd ] || skip "needs procfs (Linux)"
  make_root
  "$WT" co feature-flat >/dev/null

  ( cd "$ROOT/trees/feature-flat" && exec sleep 60 ) &
  local pid=$!
  sleep 0.5

  run "$WT" rm feature-flat
  [ "$status" -ne 0 ]
  [[ "$output" == *"running inside"* ]]
  [[ "$output" == *"$pid"* ]]
  [ -d "$ROOT/trees/feature-flat" ]

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true

  # with the process gone, removal proceeds
  run "$WT" rm feature-flat
  [ "$status" -eq 0 ]
  [ ! -d "$ROOT/trees/feature-flat" ]
}

@test "rm --force overrides the process guard" {
  [ -e /proc/self/cwd ] || skip "needs procfs (Linux)"
  make_root
  "$WT" co feature-flat >/dev/null

  ( cd "$ROOT/trees/feature-flat" && exec sleep 60 ) &
  local pid=$!
  sleep 0.5

  run "$WT" rm feature-flat --force
  [ "$status" -eq 0 ]
  [ ! -d "$ROOT/trees/feature-flat" ]

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

# ---------------------------------------------------------------- interactive reconciliation
#
# These are the only tests that exercise the prompt. Everything else drives
# reconciliation through --on-conflict, which bypasses it entirely.

# Set up a worktree whose copy of a template has diverged from the template.
drifted_worktree() {
  seed_template "$ROOT/__wt" .envrc.private "SECRET=1"
  "$WT" co feature-flat >/dev/null
  printf 'SECRET=2\n' > "$ROOT/trees/feature-flat/.envrc.private"
}

@test "interactive: port back writes the worktree copy to the template" {
  require_expect
  make_root
  drifted_worktree

  run wt_rm_interactive feature-flat p
  [ "$status" -eq 0 ]
  [ "$(cat "$ROOT/__wt/templates/.envrc.private")" = "SECRET=2" ]
  [ ! -d "$ROOT/trees/feature-flat" ]
}

@test "interactive: discard removes the worktree and leaves the template alone" {
  require_expect
  make_root
  drifted_worktree

  run wt_rm_interactive feature-flat d
  [ "$status" -eq 0 ]
  [ "$(cat "$ROOT/__wt/templates/.envrc.private")" = "SECRET=1" ]
  [ ! -d "$ROOT/trees/feature-flat" ]
}

@test "interactive: abort keeps both the worktree and the template" {
  require_expect
  make_root
  drifted_worktree

  run wt_rm_interactive feature-flat a
  [ "$status" -ne 0 ]
  [ -d "$ROOT/trees/feature-flat" ]
  [ "$(cat "$ROOT/__wt/templates/.envrc.private")" = "SECRET=1" ]
  [ "$(cat "$ROOT/trees/feature-flat/.envrc.private")" = "SECRET=2" ]
}

@test "non-interactive reconciliation still aborts when no tty and no flag" {
  make_root
  drifted_worktree

  run "$WT" rm feature-flat
  [ "$status" -ne 0 ]
  [ -d "$ROOT/trees/feature-flat" ]
}

# ---------------------------------------------------------------- output contract

@test "stdout carries the path alone, diagnostics go to stderr" {
  make_root
  run --separate-stderr "$WT" co feature-flat
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = "$ROOT/trees/feature-flat" ]
  # co repairs the missing upstream here, and says so -- on stderr
  [[ "$stderr" == *"set upstream"* ]]
}

@test "wgit drives the bare project repo, tgit the tooling repo" {
  make_root
  # wgit sees project branches; the tooling repo has none of them
  run wt_at "$ROOT" wgit branch --list feature-flat
  [ "$status" -eq 0 ]
  [[ "$output" == *"feature-flat"* ]]

  run wt_at "$ROOT" tgit branch --list feature-flat
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  # and they report different git dirs
  run wt_at "$ROOT" wgit rev-parse --git-dir
  [[ "$output" == *".worktrees_git"* ]]
  run wt_at "$ROOT" tgit rev-parse --git-dir
  [[ "$output" == *".tooling_git"* ]]
}
