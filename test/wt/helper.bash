# Fixture helpers for the wt test suite.
#
# Each test gets a throwaway workspace: a bare "origin" with a known set of
# branches, and a root built from it by `wt clone`. HOME is redirected into the
# fixture so the real ~/.config/wt can never take part.

WT="${WT:-$BATS_TEST_DIRNAME/../../bin/wt}"

# Branches pushed to the fixture origin, chosen to cover the awkward cases:
#   feature-flat          ordinary name
#   jnm/feature-slashed   a slash, which must flatten in the directory only
#
# Deliberately NO branch named after a subcommand: the point of the `help` test
# is that running `wt help` must not bring such a branch into existence.
FIXTURE_BRANCHES=(feature-flat jnm/feature-slashed)

# NOTE: `git clone --bare` copies every remote head into refs/heads/, so a fresh
# root has a local branch for every branch on origin -- and none of them has an
# upstream configured. That is not an artefact of the fixture; it is why so many
# branches in ~/obsidian/ctsa track nothing.

setup_fixture() {
  FIXTURE=$(mktemp -d "${BATS_TEST_TMPDIR:-/tmp}/wtfix.XXXXXX")
  export FIXTURE

  export HOME="$FIXTURE/home"
  mkdir -p "$HOME"

  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

  git init -q --bare "$FIXTURE/origin.git"
  # `git init --bare` points HEAD at whatever init.defaultBranch says, which may
  # name a branch that is never pushed. Pin it so default-branch detection has
  # something real to find.
  git --git-dir="$FIXTURE/origin.git" symbolic-ref HEAD refs/heads/main

  # Stand-in for the shared tooling repo that each root's tooling_git clones.
  # Pointed at by WT_TOOLING_REPO so no test ever reaches the network.
  git init -q --bare "$FIXTURE/tooling-origin.git"
  git --git-dir="$FIXTURE/tooling-origin.git" symbolic-ref HEAD refs/heads/main
  git init -q "$FIXTURE/tooling-src"
  (
    cd "$FIXTURE/tooling-src"
    git symbolic-ref HEAD refs/heads/main
    printf '# tooling\n' > TOOLING.md
    git add TOOLING.md
    git commit -qm "tooling base"
    git remote add origin "$FIXTURE/tooling-origin.git"
    git push -q origin main
  )
  export WT_TOOLING_REPO="$FIXTURE/tooling-origin.git"

  git init -q "$FIXTURE/src"
  (
    cd "$FIXTURE/src"
    git symbolic-ref HEAD refs/heads/main
    echo base > README
    # .envrc.private is a gitignored secret in real repos. It matters here: an
    # untracked template file would trip wt rm's dirty-tree guard before
    # reconciliation is ever reached.
    printf '.envrc.private\n' > .gitignore
    git add README .gitignore
    git commit -qm init
    git remote add origin "$FIXTURE/origin.git"
    git push -q origin main
    for b in "${FIXTURE_BRANCHES[@]}"; do
      git checkout -q -b "$b" main
      echo "$b" > marker.txt
      git add -A
      git commit -qm "work on $b"
      git push -q origin "$b"
      git checkout -q main
    done
  )
}

teardown_fixture() {
  [ -n "${FIXTURE:-}" ] && rm -rf "$FIXTURE"
  return 0
}

# Build a root at $FIXTURE/<name> and cd into its default worktree.
make_root() {
  local name=${1:-proj}
  ROOT="$FIXTURE/$name"
  export ROOT
  ( cd "$FIXTURE" && "$WT" clone "$FIXTURE/origin.git" "$name" ) >/dev/null
  cd "$ROOT/trees/main"
}

# An ordinary (non-bare) clone of the fixture origin, the kind `adopt` takes.
make_source_clone() {
  local name=${1:-myclone}
  git clone -q "$FIXTURE/origin.git" "$FIXTURE/$name"
  printf '%s\n' "$FIXTURE/$name"
}

# Run wt with a given working directory.
wt_at() {
  local dir=$1; shift
  ( cd "$dir" && "$WT" "$@" )
}

# Seed a template into a layer. seed_template <layer-dir> <relpath> <content>
#   layer-dir is either "$ROOT/__wt" or a directory under $WT_SHARED_DIR
seed_template() {
  local layer=$1 rel=$2 content=$3
  mkdir -p "$layer/templates/$(dirname "$rel")"
  printf '%s\n' "$content" > "$layer/templates/$rel"
}

# seed_hook <hooks-dir> <event> <body> -- the directory is given directly, since
# the shared repo is kind-first (hooks/common, hooks/<name>) while a root's own
# hooks live at __wt/hooks.
seed_hook() {
  local dir=$1 event=$2 body=$3
  mkdir -p "$dir"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$dir/$event"
  chmod +x "$dir/$event"
}

# Drive `wt rm` through its interactive reconciliation prompt, answering with
# $2 (p, d or a). Needs a pty, hence expect.
wt_rm_interactive() {
  expect "$BATS_TEST_DIRNAME/interactive.exp" "$WT" "$1" "$2"
}

require_expect() {
  command -v expect >/dev/null 2>&1 || \
    skip "expect not on PATH (nix shell nixpkgs#bats nixpkgs#expect -c bats test/wt/)"
}

upstream_of() { git --git-dir="$ROOT/worktrees_git" rev-parse --abbrev-ref --symbolic-full-name "$1@{upstream}" 2>/dev/null; }
branch_exists() { git --git-dir="$ROOT/worktrees_git" rev-parse --verify --quiet "refs/heads/$1" >/dev/null 2>&1; }
