#!/usr/bin/env bash
# The install command of the homepage:
#
#   curl -fsSL https://axlang.dev/install.sh | bash
#   curl -fsSL https://axlang.dev/install.sh | bash -s <ref>
#
# This file holds no code of Axiom. When https://axlang.dev/get holds a build
# (scripts/publish-get.sh), it runs the get.sh there, which downloads the
# binary of that build: no GitHub account is needed. Otherwise, and always
# for a <ref>, it asks the GitHub CLI, with your own sign-in, for the file
# `get.sh` of DotNaos/axiom and runs it; that repository is private, so this
# installs for people who may read it. What gets installed, and its settings
# (AXIOM_BIN_DIR and the others), are described at the head of get.sh.
#
# <ref>   a branch, tag or commit; the default branch when left out
#
# get.sh receives INSTALL_REPOSITORY (owner/name), INSTALL_REF (the ref asked
# for) and INSTALL_COMMIT (the commit it resolved to), and from the downloads
# INSTALL_BASE (their address) and INSTALL_COMMIT (the build they are of).
# AXIOM_GET overrides that address, so a copy can be tried (file:///…).

set -euo pipefail

main() {
  local repository="DotNaos/axiom" ref="" default commit workdir
  local base="${AXIOM_GET:-https://axlang.dev/get}"

  say() { printf 'install: %s\n' "$*" >&2; }
  fail() { say "$*"; exit 1; }
  usage() {
    say "usage: curl -fsSL https://axlang.dev/install.sh | bash [-s <ref>]"
    say "       <ref> is a branch, tag or commit of $repository"
    exit 2
  }

  case $# in
    0) ;;
    1) ref="$1" ;;
    *) usage ;;
  esac
  case "$ref" in -*) usage ;; esac
  [[ -z "$ref" || "$ref" =~ ^[A-Za-z0-9_][A-Za-z0-9._/-]*$ ]] || fail "'$ref' is not a branch, tag or commit"
  [[ "$base" =~ ^(https://|file:///)[A-Za-z0-9._~/:%-]+$ ]] || fail "'$base' (AXIOM_GET) is not an https:// or file:/// address"
  base="${base%/}"

  workdir="$(mktemp -d "${TMPDIR:-/tmp}/axiom-install.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf -- '$workdir'" EXIT

  # The downloads, when they hold a build and no <ref> was asked for.
  if [ -z "$ref" ] && command -v curl >/dev/null 2>&1 \
    && commit="$(curl -fsSL "$base/build" 2>/dev/null | head -n 1)" \
    && [[ "$commit" =~ ^[0-9a-f]{40}$ ]] \
    && curl -fsSL "$base/get.sh" -o "$workdir/get.sh" 2>/dev/null && [ -s "$workdir/get.sh" ]; then
    say "running get.sh of build ${commit:0:12} from $base"
    run INSTALL_BASE="$base" INSTALL_COMMIT="$commit"
    return
  fi

  command -v gh >/dev/null 2>&1 || fail "the GitHub CLI is needed and was not found: https://cli.github.com"
  gh auth status --hostname github.com >/dev/null 2>&1 || fail "the GitHub CLI is not signed in: run 'gh auth login' and try again"

  default="$(gh api "repos/$repository" --jq .default_branch 2>/dev/null)" \
    || fail "$repository was not found, or your GitHub sign-in may not read it"
  [ -n "$ref" ] || ref="$default"

  commit="$(gh api "repos/$repository/commits/$ref" --jq .sha 2>/dev/null)" \
    || fail "$repository has no branch, tag or commit '$ref'"
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "$repository gave no commit for '$ref'"

  gh api -H "Accept: application/vnd.github.raw" \
    "repos/$repository/contents/get.sh?ref=$commit" > "$workdir/get.sh" 2>/dev/null \
    || fail "$repository has no get.sh at '$ref', so there is nothing to install"
  [ -s "$workdir/get.sh" ] || fail "get.sh of $repository at '$ref' is empty"

  say "running get.sh of $repository at ${commit:0:12} ($ref)"
  run INSTALL_REPOSITORY="$repository" INSTALL_REF="$ref" INSTALL_COMMIT="$commit"
}

# get.sh with the settings given; stdin is this script when it is piped in, so
# get.sh gets the terminal, or nothing.
run() {
  if [ -r /dev/tty ] && [ -t 1 ]; then
    env "$@" bash "$workdir/get.sh" < /dev/tty
  else
    env "$@" bash "$workdir/get.sh" < /dev/null
  fi
}

# Nothing runs until the whole file has arrived.
main "$@"
