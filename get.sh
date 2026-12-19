#!/usr/bin/env bash
# Installs Axiom: the `axiom` command with its editor page, then hands over to `axiom setup`, which asks
# which parts to add (the authoring skill for coding agents and, when a VS
# Code CLI is found, the VS Code extension) and keeps the choice for
# `axiom update`. On a terminal it asks; without one, or with AXIOM_YES=1, it
# installs what the settings below name.
#
#   curl -fsSL https://axlang.dev/install.sh | bash [-s <ref>]
#
# Two places it takes the files from. With INSTALL_BASE (set by install.sh
# when https://axlang.dev/get holds a build) it downloads them from there with
# curl: no GitHub account, no build, only the machines a binary is published
# for (scripts/publish-get.sh puts them there). Otherwise, for a person signed
# in to the GitHub CLI who may read the repository, it takes a published
# binary of the repository (scripts/publish-binary.sh) and builds from source
# with Cargo when there is none.
# Everything after the command is `axiom setup`'s: the skill comes out of the
# binary, the extension is the published package `axiom.vsix`, never built
# here. Safe to run again: it replaces the command, the skill and the
# extension in place.
#
# A binary can be older than the repository, and the skills in it with it
# (axiom and problem-model). So when `axiom setup` is done, the files of each
# installed skill are brought to those of the commit this runs for
# (skills/<name> there), through the GitHub CLI; from
# the downloads, to those of the default branch when a GitHub sign-in can read
# the repository. Only a file that differs is fetched and written. A file
# that is there and not part of the skill is left where it is and named;
# nothing is removed. Run again, it writes nothing. AXIOM_ONLY=skill does this
# and nothing else (`axiom update --skill`).
#
#   AXIOM_BIN_DIR    where the command goes (default ~/.local/bin)
#   AXIOM_BUILD=1    build from source even when a binary is published
#   AXIOM_LOCAL_EDITOR=0   skip the local editor service on this run
#   AXIOM_SKILLS=0   leave the skill out
#   AXIOM_EXTENSION=0  leave the VS Code extension out
#   AXIOM_CODE       the VS Code CLI to install into (default: code-insiders,
#                    else code)
#   AXIOM_YES=1      ask nothing: install the parts the settings above name
#   AXIOM_ONLY=skill leave the command and the extension as they are and bring
#                    the installed skill up to date
#   INSTALL_REPOSITORY, INSTALL_REF, INSTALL_COMMIT   set by install.sh;
#                    default DotNaos/axiom at its default branch
#   INSTALL_BASE     set by install.sh: the address of the downloads
#                    (https://… or, to try them, file:///…); INSTALL_COMMIT
#                    is then the build they are of

set -euo pipefail

main() {
  local repository="${INSTALL_REPOSITORY:-DotNaos/axiom}"
  local ref="${INSTALL_REF:-}" commit="${INSTALL_COMMIT:-}"
  local bin_dir="${AXIOM_BIN_DIR:-$HOME/.local/bin}"
  local build="${AXIOM_BUILD:-0}" skills="${AXIOM_SKILLS:-1}"
  local editor="${AXIOM_LOCAL_EDITOR:-1}"
  local extension="${AXIOM_EXTENSION:-1}" code="${AXIOM_CODE:-}"
  local yes="${AXIOM_YES:-0}" base="${INSTALL_BASE:-}" only="${AXIOM_ONLY:-}"
  local platform tag exact src asset from=""
  work=""
  stage=""

  say() { printf 'axiom: %s\n' "$*" >&2; }
  fail() { say "$*"; exit 1; }

  [ $# -eq 0 ] || fail "get.sh takes no arguments; see the head of the file for its settings"
  [[ "$build" == 0 || "$build" == 1 ]] || fail "AXIOM_BUILD must be 0 or 1"
  [[ "$editor" == 0 || "$editor" == 1 ]] || fail "AXIOM_LOCAL_EDITOR must be 0 or 1"
  [[ "$skills" == 0 || "$skills" == 1 ]] || fail "AXIOM_SKILLS must be 0 or 1"
  [[ "$extension" == 0 || "$extension" == 1 ]] || fail "AXIOM_EXTENSION must be 0 or 1"
  [[ "$yes" == 0 || "$yes" == 1 ]] || fail "AXIOM_YES must be 0 or 1"
  [[ -z "$only" || "$only" == skill ]] || fail "AXIOM_ONLY must be skill or left out"

  # The name git gives the content of a file.
  blob_of() {
    local size
    size="$(wc -c < "$1" | tr -d ' ')"
    if command -v sha1sum >/dev/null 2>&1; then { printf 'blob %s\0' "$size"; cat "$1"; } | sha1sum | cut -d' ' -f1
    else { printf 'blob %s\0' "$size"; cat "$1"; } | shasum -a 1 | cut -d' ' -f1
    fi
  }
  # The installed skills brought to skills/<name> of one commit ($1; the
  # newest of the default branch when empty). $2 is "quiet" where a person
  # without a sign-in is the usual case and nothing is to be said about it.
  # For each skill it writes the files that differ, all of them or none, and
  # removes nothing. A skill that is not installed is not installed here:
  # that is `axiom setup`'s, which links it into each agent's folder.
  refresh_skill() {
    local at="$1" quiet="${2:-}" skill
    stays() { [ "$quiet" = quiet ] || say "the skill stays as installed: $*"; return 0; }
    if [ ! -d "$HOME/.agents/skills/axiom" ]; then
      [ "$only" != skill ] || say "the skill is not installed ($HOME/.agents/skills/axiom is not there); 'axiom setup' installs it"
      return 0
    fi
    command -v gh >/dev/null 2>&1 || { stays "the GitHub CLI was not found"; return 0; }
    gh auth status --hostname github.com >/dev/null 2>&1 || { stays "the GitHub CLI is not signed in"; return 0; }
    if [ -z "$at" ]; then
      at="$(gh api "repos/$repository" --jq .default_branch 2>/dev/null)" \
        && at="$(gh api "repos/$repository/commits/$at" --jq .sha 2>/dev/null)" \
        || { stays "your GitHub sign-in may not read $repository"; return 0; }
    fi
    for skill in axiom problem-model; do refresh_one "$skill"; done
    return 0
  }
  # One skill of refresh_skill, which gives it `at`, `quiet` and `stays`.
  refresh_one() {
    local skill="$1" dir="$HOME/.agents/skills/$1"
    local tree list paths sha path target name noun count=0 written="" extra="" changed=0
    if [ ! -d "$dir" ]; then
      [ "$quiet" = quiet ] || say "the skill $skill is not installed ($dir is not there); 'axiom setup' of a build that carries it installs it"
      return 0
    fi
    [ ! -L "$dir" ] || { stays "$dir is a link to another place"; return 0; }
    tree="$(gh api "repos/$repository/contents/skills?ref=$at" \
      --jq ".[] | select(.name == \"$skill\" and .type == \"dir\") | .sha" 2>/dev/null)" || tree=""
    [[ "$tree" =~ ^[0-9a-f]{40}$ ]] || { stays "skills/$skill of $repository at ${at:0:12} could not be read"; return 0; }
    list="$(gh api "repos/$repository/git/trees/$tree?recursive=1" \
      --jq '.tree[] | select(.type == "blob") | "\(.sha) \(.path)"' 2>/dev/null)" || list=""
    [ -n "$list" ] || { stays "the files of skills/$skill at ${at:0:12} could not be listed"; return 0; }
    # First every file that differs is fetched and checked; then they are written.
    mkdir -p "$work/skill/$skill"
    while IFS=' ' read -r sha path; do
      [ -n "$path" ] || continue
      [[ "$sha" =~ ^[0-9a-f]{40}$ && "$path" =~ ^[A-Za-z0-9._/-]+$ && "$path" != /* && "$path" != *..* ]] \
        || { stays "skills/$skill at ${at:0:12} names a file this does not write: '$path'"; return 0; }
      count=$((count + 1))
      target="$dir/$path"
      [ ! -L "$target" ] && [ ! -d "$target" ] \
        || { stays "'$target' is a link or a folder where the skill has a file"; return 0; }
      if [ -f "$target" ] && [ "$(blob_of "$target")" = "$sha" ]; then continue; fi
      mkdir -p "$work/skill/$skill/$(dirname "$path")"
      gh api -H "Accept: application/vnd.github.raw" "repos/$repository/git/blobs/$sha" \
        > "$work/skill/$skill/$path" 2>/dev/null && [ "$(blob_of "$work/skill/$skill/$path")" = "$sha" ] \
        || { stays "'$path' of skills/$skill at ${at:0:12} could not be fetched"; return 0; }
      written="$written${written:+, }$path"
      changed=$((changed + 1))
    done <<< "$list"
    while IFS=' ' read -r sha path; do
      [ -n "$path" ] && [ -f "$work/skill/$skill/$path" ] || continue
      target="$dir/$path"
      mkdir -p "$(dirname "$target")"
      cp "$work/skill/$skill/$path" "$target.axiom-new" && chmod 644 "$target.axiom-new" && mv -f -- "$target.axiom-new" "$target"
    done <<< "$list"
    # What is there and no file of the skill: left, and named.
    paths="$(cut -d' ' -f2- <<< "$list")"
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      name="${name#"$dir"/}"
      grep -Fxq -- "$name" <<< "$paths" || extra="$extra${extra:+, }$name"
    done <<< "$(find "$dir" -type f 2>/dev/null | sort)"
    noun=files
    [ "$count" != 1 ] || noun=file
    if [ "$changed" = 0 ]; then
      say "the skill is current: the $count $noun of skills/$skill at ${at:0:12}, in $dir"
    else
      say "the skill was brought to ${at:0:12}: wrote $changed of $count $noun ($written) in $dir"
    fi
    [ -z "$extra" ] || say "left where it is, no file of the skill: $extra, in $dir"
    return 0
  }
  # `axiom setup` looks for code-insiders, else code; a CLI named here must be there.
  if [ "$extension" = 1 ] && [ -n "$code" ]; then
    command -v "$code" >/dev/null 2>&1 || fail "the VS Code CLI '$code' (AXIOM_CODE) was not found"
  fi
  [[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || fail "'$repository' is not owner/name"

  # The skill alone: nothing below is needed, and a missing sign-in is no failure.
  if [ "$only" = skill ]; then
    [[ -z "$commit" || "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "'$commit' is not a commit"
    work="$(mktemp -d "${TMPDIR:-/tmp}/axiom-get.XXXXXX")"
    trap 'rm -rf -- "$work"' EXIT
    if [ -n "$base" ]; then refresh_skill ""; else refresh_skill "$commit"; fi
    return 0
  fi

  if [ -n "$base" ]; then
    [[ "$base" =~ ^(https://|file:///)[A-Za-z0-9._~/:%-]+$ ]] || fail "'$base' (INSTALL_BASE) is not an https:// or file:/// address"
    base="${base%/}"
    command -v curl >/dev/null 2>&1 || fail "curl is needed and was not found"
    [ "$build" = 0 ] || fail "the downloads at $base hold no source to build from; leave AXIOM_BUILD out"
    [ -n "$commit" ] || commit="$(curl -fsSL "$base/build" 2>/dev/null | head -n 1)" \
      || fail "$base/build could not be read"
  else
    command -v gh >/dev/null 2>&1 || fail "the GitHub CLI is needed and was not found: https://cli.github.com"
    gh auth status --hostname github.com >/dev/null 2>&1 || fail "the GitHub CLI is not signed in: run 'gh auth login'"
    command -v tar >/dev/null 2>&1 || fail "tar is needed and was not found"
  fi

  if [ -z "$commit" ]; then
    [ -n "$ref" ] || ref="$(gh api "repos/$repository" --jq .default_branch 2>/dev/null)" \
      || fail "$repository was not found, or your GitHub sign-in may not read it"
    commit="$(gh api "repos/$repository/commits/$ref" --jq .sha 2>/dev/null)" \
      || fail "$repository has no branch, tag or commit '$ref'"
  fi
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "'$commit' is not a commit"

  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) platform="darwin-arm64" ;;
    Darwin-x86_64) platform="darwin-x86_64" ;;
    Linux-x86_64) platform="linux-x86_64" ;;
    Linux-aarch64 | Linux-arm64) platform="linux-aarch64" ;;
    *) platform="" ;;
  esac

  [ ! -d "$bin_dir/axiom" ] || fail "'$bin_dir/axiom' is a folder; refusing to replace it"
  work="$(mktemp -d "${TMPDIR:-/tmp}/axiom-get.XXXXXX")"
  trap 'rm -rf -- "$work"; [ -z "$stage" ] || rm -f -- "$stage"' EXIT

  # The release that carries a file: the one of this commit, else the newest.
  exact="build-${commit:0:12}"
  release_with() {
    gh api "repos/$repository/releases?per_page=50" --jq \
      "[.[] | select(.tag_name | startswith(\"build-\")) | select(any(.assets[]; .name == \"$1\"))] | sort_by([.created_at, .published_at]) | reverse | (map(select(.tag_name == \"$exact\")) + .) | .[0].tag_name // \"\"" 2>/dev/null || true
  }
  # Whether a downloaded file is the one its checksum file names.
  matches() {
    local want have
    want="$(cut -d' ' -f1 < "$1.sha256")"
    if command -v sha256sum >/dev/null 2>&1; then have="$(sha256sum "$1" | cut -d' ' -f1)"
    else have="$(shasum -a 256 "$1" | cut -d' ' -f1)"
    fi
    [ -n "$want" ] && [ "$want" = "$have" ]
  }

  # The downloads: the binary of their build for this machine, or nothing.
  asset=""
  if [ -n "$base" ]; then
    [ -n "$platform" ] || fail "no binary is published for $(uname -s) $(uname -m); nothing was installed"
    mkdir -p "$work/bin"
    curl -fsSL "$base/axiom-$platform" -o "$work/bin/axiom-$platform" 2>/dev/null \
      && curl -fsSL "$base/axiom-$platform.sha256" -o "$work/bin/axiom-$platform.sha256" 2>/dev/null \
      || fail "no binary is published for $platform at $base; nothing was installed"
    matches "$work/bin/axiom-$platform" || fail "the binary at $base does not match its checksum; nothing was installed"
    asset="$work/bin/axiom-$platform"
    from="download of build ${commit:0:12} from $base"
  fi

  # A published binary: the one of this commit, else the newest one.
  if [ -z "$asset" ] && [ "$build" = 0 ] && [ -n "$platform" ]; then
    tag="$(release_with "axiom-$platform")"
    if [ -n "$tag" ]; then
      mkdir -p "$work/bin"
      if gh release download "$tag" --repo "$repository" --dir "$work/bin" \
        --pattern "axiom-$platform" --pattern "axiom-$platform.sha256" >/dev/null 2>&1 \
        && [ -s "$work/bin/axiom-$platform" ] && [ -s "$work/bin/axiom-$platform.sha256" ]; then
        matches "$work/bin/axiom-$platform" || fail "the binary of $tag does not match its checksum; nothing was installed"
        asset="$work/bin/axiom-$platform"
        from="published binary $tag"
        [ "$tag" = "$exact" ] || say "no binary is published for ${commit:0:12} yet; taking the newest one, $tag"
      else
        say "the binary of $tag could not be fetched; building from source"
      fi
    fi
  fi

  if [ -z "$asset" ]; then
    command -v cargo >/dev/null 2>&1 || fail "no binary is published for this machine (${platform:-unknown}) and Cargo was not found: install Rust (https://rustup.rs) and run this again"
    say "building from source with Cargo (no published binary for ${platform:-this machine})"
    # The files of exactly this commit.
    src="$work/src"
    mkdir -p "$src"
    gh api "repos/$repository/tarball/$commit" > "$work/src.tar.gz" 2>/dev/null \
      || fail "could not fetch $repository at ${commit:0:12}"
    tar -xzf "$work/src.tar.gz" -C "$src" --strip-components=1
    from="built from source at ${commit:0:12}"
    if [ "$editor" = 1 ]; then
      local libdir
      libdir="$(rustc --print target-libdir --target wasm32-unknown-unknown 2>/dev/null || true)"
      if command -v npm >/dev/null 2>&1 && [ -n "$libdir" ] && compgen -G "$libdir/libcore-*.rlib" >/dev/null; then
        (cd "$src" && export AXIOM_COMMIT="$commit" CARGO_TARGET_DIR="$work/target" &&
          npm ci --no-audit --no-fund && npm run build) >&2
      else
        say "building just the command: the editor needs npm and the wasm32-unknown-unknown Rust target"
      fi
    fi
    (cd "$src" && AXIOM_COMMIT="$commit" cargo build --locked --release -p axiom-cli --target-dir "$work/target") >&2
    asset="$work/target/release/axiom"
    [ -x "$asset" ] || fail "the build gave no axiom binary"
  fi

  chmod 755 "$asset"
  "$asset" --version >/dev/null 2>&1 || fail "the binary does not run on this machine; nothing was installed"
  if [ "$editor" = 1 ] && [[ "$("$asset" setup --help 2>&1)" != *--local-editor* ]]; then
    say "the selected build predates axiom.localhost. Use AXIOM_BUILD=1 with the current repository for the local editor."
  fi

  mkdir -p -- "$bin_dir"
  stage="$(mktemp "$bin_dir/.axiom-get.XXXXXX")"
  install -m 755 "$asset" "$stage"
  [ ! -d "$bin_dir/axiom" ] || fail "'$bin_dir/axiom' became a folder"
  mv -f -- "$stage" "$bin_dir/axiom"
  stage=""
  say "installed $bin_dir/axiom ($from)"
  # The rest is the command's own: `axiom setup` asks which parts to install
  # (its screens are crates/axiom-cli/src/setup.axiom), installs the skill and
  # the extension, and keeps the choice for `axiom update`. Every published
  # binary since build-28171e019777 has it, and so does every build from source.
  "$bin_dir/axiom" setup --help >/dev/null 2>&1 \
    || fail "the axiom installed from $from has no 'axiom setup'; run this again with AXIOM_BUILD=1"
  local args=()
  [ "$skills" = 1 ] || args+=(--no-skill)
  [ "$extension" = 1 ] || args+=(--no-extension)
  [ -z "$code" ] || args+=(--code "$code")
  [ "$yes" = 0 ] || args+=(--yes)
  local status=0
  INSTALL_REPOSITORY="$repository" INSTALL_COMMIT="$commit" INSTALL_BASE="$base" \
    "$bin_dir/axiom" setup ${args[@]+"${args[@]}"} || status=$?
  # 130: the person left the choice; the command is installed all the same.
  [ "$status" = 130 ] && status=0
  # The skill of the binary may be older than the repository.
  if [ "$skills" = 1 ]; then
    if [ -n "$base" ]; then refresh_skill "" quiet; else refresh_skill "$commit"; fi
  fi
  return "$status"
}

# Nothing runs until the whole file has arrived.
main "$@"
