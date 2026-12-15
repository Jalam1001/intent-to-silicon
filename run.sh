#!/usr/bin/env bash
# run.sh - install, update and launch Intent to Silicon in QEMU (Termux on Android).
#
#   bash run.sh               check for a newer release, update if needed, launch
#   bash run.sh --offline     launch the installed release without going online
#   bash run.sh --rollback    switch back to the previously installed release, launch
#   bash run.sh --use v0.1    switch to an installed release, launch
#   bash run.sh --list        list installed releases
#   bash run.sh --update-only update if needed, do not launch
#   bash run.sh --no-self-update  as above, but never replace this script
#   bash run.sh --help
#
# Each release also carries its own run.sh, listed in SHA256SUMS. After an online
# update check, if the newest release's verified run.sh differs from this file,
# this file is replaced with it (a backup is kept) and the new one is started.
# Set I2S_NO_SELF_UPDATE=1, or pass --no-self-update, to keep this file as it is.
#
# Files live in $I2S_HOME (default ~/.intent-to-silicon):
#   releases/<tag>/   one verified release per directory, never modified after install
#   current, previous symlinks to release directories
# Updates are atomic: a release is downloaded into a staging directory, checked
# against its SHA256SUMS, and only then renamed into releases/ and made current.
# An interrupted or corrupt download never touches the working installation.
set -uo pipefail

REPO="${I2S_REPO:-Jalam1001/intent-to-silicon}"
BASE_URL="${I2S_BASE_URL:-https://github.com}"   # overridable for tests
HOME_DIR="${I2S_HOME:-$HOME/.intent-to-silicon}"
QEMU="${I2S_QEMU:-qemu-system-aarch64}"
ASSETS=(system.img SHA256SUMS manifest.txt)
OPTIONAL_ASSETS=(run.sh)   # releases before v0.1 do not have it
SELF_UPDATE=1; [ -n "${I2S_NO_SELF_UPDATE:-}" ] && SELF_UPDATE=0
ORIG_ARGS=("$@")
LATEST=""

say()  { printf '%s\n' "$*"; }
warn() { printf 'run.sh: %s\n' "$*" >&2; }
die()  { warn "$*"; exit 1; }

usage() { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; }

MODE=normal
USE_TAG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --offline) MODE=offline ;;
    --rollback) MODE=rollback ;;
    --use) shift; [ $# -gt 0 ] || die "--use needs a version, for example --use v0.1"; MODE=use; USE_TAG="$1" ;;
    --list) MODE=list ;;
    --update-only) MODE=update-only ;;
    --no-self-update) SELF_UPDATE=0 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (see bash run.sh --help)" ;;
  esac
  shift
done

# ---------------------------------------------------------------- environment

is_termux() {
  [ -n "${TERMUX_VERSION:-}" ] || case "${PREFIX:-}" in *com.termux*) true ;; *) false ;; esac
}

detect_env() {
  if is_termux; then
    local av=""
    command -v getprop >/dev/null 2>&1 && av="$(getprop ro.build.version.release 2>/dev/null)"
    say "Environment: Android ${av:-(version unknown)}, Termux ${TERMUX_VERSION:-}"
  else
    say "Environment: $(uname -s) $(uname -m) (not Termux; continuing)"
  fi
}

check_qemu() {
  if ! command -v "$QEMU" >/dev/null 2>&1; then
    if is_termux; then
      die "$QEMU not found. Install it once with: pkg install qemu-system-aarch64-headless"
    fi
    die "$QEMU not found. Install QEMU for AArch64 (for example: apt install qemu-system-arm)"
  fi
  # First make sure QEMU runs at all. A partly upgraded Termux can leave it unable
  # to load a shared library (seen: libssl.so.4 not found for libspice-server.so).
  local out rc
  out="$("$QEMU" --version 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -ne 0 ]; then
    warn "$QEMU is installed but does not start (exit status $rc). It said:"
    printf '%s\n' "$out" | head -n 5 | sed 's/^/    /' >&2
    if is_termux; then
      die "this usually means Termux packages are out of step. Update them all with: pkg upgrade"
    fi
    die "fix the QEMU installation, then run this again"
  fi
  # Capture the list first: with pipefail, "qemu | grep -q" can fail even when
  # raspi3b is listed, because grep exits early and QEMU gets SIGPIPE.
  out="$("$QEMU" -machine help 2>&1)" || true
  if ! grep -q '^raspi3b ' <<<"$out"; then
    warn "$QEMU does not list the raspi3b machine. Its machine list starts with:"
    printf '%s\n' "$out" | head -n 5 >&2
    die "a QEMU with the raspi3b machine is needed"
  fi
}

need() { command -v "$1" >/dev/null 2>&1 || die "missing $1 (Termux: pkg install $2)"; }

# ---------------------------------------------------------------- local state

link_target() { [ -L "$HOME_DIR/$1" ] && basename "$(readlink "$HOME_DIR/$1")"; }

# Point a symlink at releases/<tag>, atomically (rename over the old link).
set_link() {
  local name=$1 tag=$2
  ln -s "releases/$tag" "$HOME_DIR/.$name.new" && mv -Tf "$HOME_DIR/.$name.new" "$HOME_DIR/$name"
}

# Check a release directory against its own SHA256SUMS. Prints nothing on success.
verify_dir() {
  local dir=$1 f want got
  [ -f "$dir/SHA256SUMS" ] || { warn "$dir: SHA256SUMS missing"; return 1; }
  for f in system.img manifest.txt; do
    [ -f "$dir/$f" ] || { warn "$dir: $f missing"; return 1; }
    want="$(awk -v f="$f" '$2 == f || $2 == "*" f { print $1 }' "$dir/SHA256SUMS")"
    [ -n "$want" ] || { warn "$dir: no checksum listed for $f"; return 1; }
    got="$(sha256sum "$dir/$f" | awk '{ print $1 }')"
    [ "$want" = "$got" ] || { warn "$dir: SHA-256 mismatch for $f (expected $want, got $got)"; return 1; }
  done
  # run.sh is optional, but if it is present it must match its listed checksum.
  if [ -f "$dir/run.sh" ]; then
    want="$(awk '$2 == "run.sh" || $2 == "*run.sh" { print $1 }' "$dir/SHA256SUMS")"
    got="$(sha256sum "$dir/run.sh" | awk '{ print $1 }')"
    [ -n "$want" ] && [ "$want" = "$got" ] || { warn "$dir: run.sh does not match SHA256SUMS"; return 1; }
  fi
}

# Version order: v0.10 > v0.9 > v0.1 > v0.1-rc2 > v0.1-rc1.
# A "-suffix" is a pre-release of the same number: it becomes "~suffix", which
# version sort places before the plain number.
vkey() { case "$1" in *-*) printf '%s~%s\n' "${1%%-*}" "${1#*-}" ;; *) printf '%s\n' "$1" ;; esac; }
newer() {
  [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$(vkey "$1")" "$(vkey "$2")" | sort -V | tail -n1)" = "$(vkey "$1")" ]
}

# ---------------------------------------------------------------- network

latest_tag() {
  # GitHub redirects /releases/latest to /releases/tag/<tag> of the newest
  # stable (non-draft, non-prerelease) release. No API token or rate limit.
  local url
  url="$(curl -fsSL --connect-timeout 10 --max-time 30 -o /dev/null -w '%{url_effective}' \
         "$BASE_URL/$REPO/releases/latest")" || return 1
  case "$url" in
    */releases/tag/*) printf '%s\n' "${url##*/releases/tag/}" ;;
    *) return 1 ;;
  esac
}

install_release() {
  local tag=$1 stage f
  mkdir -p "$HOME_DIR/releases" "$HOME_DIR/staging"
  stage="$(mktemp -d "$HOME_DIR/staging/$tag.XXXXXX")" || die "cannot create staging directory"
  for f in "${ASSETS[@]}"; do
    if ! curl -fsSL --connect-timeout 10 --max-time 300 --retry 2 \
         -o "$stage/$f.part" "$BASE_URL/$REPO/releases/download/$tag/$f"; then
      warn "download of $f for $tag failed; keeping the installed release"
      rm -rf "$stage"; return 1
    fi
    mv -f "$stage/$f.part" "$stage/$f"
  done
  # Optional files: fetched only if SHA256SUMS lists them; then they must verify.
  for f in "${OPTIONAL_ASSETS[@]}"; do
    awk -v f="$f" '$2 == f || $2 == "*" f { found = 1 } END { exit !found }' "$stage/SHA256SUMS" || continue
    if ! curl -fsSL --connect-timeout 10 --max-time 120 --retry 2 \
         -o "$stage/$f.part" "$BASE_URL/$REPO/releases/download/$tag/$f"; then
      warn "download of $f for $tag failed; keeping the installed release"
      rm -rf "$stage"; return 1
    fi
    mv -f "$stage/$f.part" "$stage/$f"
  done
  if ! verify_dir "$stage"; then
    warn "release $tag failed verification and was not installed"
    rm -rf "$stage"; return 1
  fi
  if ! grep -qx "tag=$tag" "$stage/manifest.txt"; then
    warn "release $tag: manifest names a different version; not installed"
    rm -rf "$stage"; return 1
  fi
  rm -rf "$HOME_DIR/releases/$tag"
  mv -T "$stage" "$HOME_DIR/releases/$tag" || { rm -rf "$stage"; return 1; }
  local cur; cur="$(link_target current || true)"
  [ -n "$cur" ] && [ "$cur" != "$tag" ] && set_link previous "$cur"
  set_link current "$tag"
  say "Installed $tag (SHA-256 verified)."
}

update() {
  need curl curl; need sha256sum coreutils
  local cur latest
  cur="$(link_target current || true)"
  say "Checking GitHub for the latest release of $REPO..."
  if ! latest="$(latest_tag)"; then
    if [ -n "$cur" ]; then say "Offline or GitHub unreachable; using installed $cur."; return 0; fi
    die "cannot reach GitHub and nothing is installed yet. Connect to the internet and run again."
  fi
  LATEST="$latest"
  if [ -z "$cur" ]; then
    say "First-time install of $latest."
    install_release "$latest" || die "installation failed; nothing was installed"
  elif newer "$latest" "$cur"; then
    say "Update available: $cur -> $latest."
    install_release "$latest" || say "Continuing with installed $cur."
  else
    say "Up to date ($cur)."
  fi
}

# Replace this script with the run.sh of the newest release, if that differs.
# Only after an online check found the newest tag and it is installed and verified,
# so a rollback or an older --use never downgrades the launcher. The new file is
# written next to this one and renamed over it (atomic; the running bash keeps
# reading the old file), the old one is kept as $HOME_DIR/run.sh.previous, and
# the new one is started once with the same arguments.
self_update() {
  [ "$SELF_UPDATE" = 1 ] && [ -z "${I2S_SELF_UPDATED:-}" ] && [ -n "$LATEST" ] || return 0
  local new="$HOME_DIR/releases/$LATEST/run.sh" me tmp
  [ -f "$new" ] || return 0
  me="$(readlink -f "$0" 2>/dev/null)" || return 0
  [ -f "$me" ] || return 0
  # sha256sum, not cmp: cmp is not in every Termux install
  [ "$(sha256sum < "$new")" = "$(sha256sum < "$me")" ] && return 0
  verify_dir "$HOME_DIR/releases/$LATEST" || { warn "launcher in $LATEST failed verification; not used"; return 0; }
  bash -n "$new" 2>/dev/null || { warn "launcher in $LATEST does not parse; not used"; return 0; }
  if [ ! -w "$(dirname "$me")" ]; then
    warn "a newer run.sh is in $LATEST, but $(dirname "$me") is not writable; keeping this one"
    return 0
  fi
  tmp="$me.new.$$"
  cp "$new" "$tmp" && chmod --reference="$me" "$tmp" 2>/dev/null; [ -f "$tmp" ] || return 0
  cp -p "$me" "$HOME_DIR/run.sh.previous" 2>/dev/null || true
  if ! mv -f "$tmp" "$me"; then rm -f "$tmp"; warn "could not replace run.sh; keeping this one"; return 0; fi
  say "Updated run.sh to the launcher from $LATEST (old one saved as $HOME_DIR/run.sh.previous)."
  I2S_SELF_UPDATED=1 exec bash "$me" "${ORIG_ARGS[@]}"
}

# ---------------------------------------------------------------- launch

launch() {
  local cur dir
  cur="$(link_target current || true)"
  [ -n "$cur" ] || die "no release installed. Run bash run.sh while online."
  dir="$HOME_DIR/releases/$cur"
  verify_dir "$dir" || die "installed $cur failed its SHA-256 check. Try: bash run.sh --rollback"
  check_qemu
  say "Intent to Silicon $cur  ($(wc -c < "$dir/system.img" | tr -d ' ') byte image, QEMU machine raspi3b)"
  say "Quit the calculator with: exit   (or press Ctrl-A then X to stop QEMU)"
  say ""
  exec "$QEMU" -M raspi3b -kernel "$dir/system.img" -nographic -no-reboot
}

# ---------------------------------------------------------------- main

mkdir -p "$HOME_DIR"
case "$MODE" in
  list)
    cur="$(link_target current || true)"; prev="$(link_target previous || true)"
    for d in $(ls -1 "$HOME_DIR/releases" 2>/dev/null | sort -V); do
      mark=""; [ "$d" = "$cur" ] && mark=" (current)"; [ "$d" = "$prev" ] && mark="$mark (previous)"
      say "$d$mark"
    done
    exit 0 ;;
  rollback)
    cur="$(link_target current || true)"; prev="$(link_target previous || true)"
    [ -n "$prev" ] && [ -d "$HOME_DIR/releases/$prev" ] || die "no previous release to roll back to"
    verify_dir "$HOME_DIR/releases/$prev" || die "previous release $prev failed its SHA-256 check"
    set_link current "$prev"; set_link previous "$cur"
    say "Rolled back: $cur -> $prev. (bash run.sh --offline keeps it; plain bash run.sh will update again.)"
    detect_env; launch ;;
  use)
    [ -d "$HOME_DIR/releases/$USE_TAG" ] || die "$USE_TAG is not installed (see bash run.sh --list)"
    verify_dir "$HOME_DIR/releases/$USE_TAG" || die "$USE_TAG failed its SHA-256 check"
    cur="$(link_target current || true)"
    [ "$cur" != "$USE_TAG" ] && { [ -n "$cur" ] && set_link previous "$cur"; set_link current "$USE_TAG"; }
    say "Using $USE_TAG."
    detect_env; launch ;;
  offline)
    detect_env; launch ;;
  update-only)
    detect_env; update; self_update ;;
  normal)
    detect_env; update; self_update; launch ;;
esac
