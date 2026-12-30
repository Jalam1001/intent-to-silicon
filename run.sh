#!/usr/bin/env bash
# run.sh - install, update and launch Intent to Silicon in QEMU (Termux on Android).
#
#   bash run.sh               check for a newer release, update if needed, ask
#                             which target to start (when run in a terminal), launch
#   bash run.sh --target chat      start the K230 chat with a small model, v0.7 (alias: qwen, 6)
#   bash run.sh --target chat --model qwen3-0.6b   ... with that model (an id from
#                             chat-models.txt, or the path of a GGUF file of your own)
#   bash run.sh --target asm       start the language model with the assembly engine, v0.6 (alias: llm-asm, 5)
#   bash run.sh --target llm       start the Raspberry Pi 3 language model, C engine, v0.5 (alias: model, story)
#   bash run.sh --target h616      start the Orange Pi Zero 2 calculator (alias: orangepi, zero2)
#   bash run.sh --target riscv64   start the RISC-V K230 calculator (alias: k230, riscv)
#   bash run.sh --target arm64     start the ARM64 Raspberry Pi 3 calculator (alias: pi3, arm)
#   bash run.sh --offline     launch the installed release without going online
#   bash run.sh --rollback    switch back to the previously installed release, launch
#   bash run.sh --use v0.1    switch to an installed release, launch
#   bash run.sh --list        list installed releases
#   bash run.sh --update-only update if needed, do not launch
#   bash run.sh --no-self-update  as above, but never replace this script
#   bash run.sh --help
# Options combine, for example: bash run.sh --offline --target k230
#
# The Orange Pi Zero 2 (Allwinner H616) machine is not in stock QEMU; this project
# adds it (qemu/patches). From v0.3 each release carries that QEMU built for
# Termux (qemu-system-aarch64-i2s, checked like every other file). On Termux on
# ARM64 run.sh downloads it and uses it; it needs the libraries of Termux's own
# qemu-system-aarch64-headless package. Elsewhere set I2S_QEMU_H616 to a QEMU
# built with the patch (I2S_FETCH_QEMU=1 downloads the Termux binary anyway).
#
# From v0.5 a release also carries llm-pi3.img (the Raspberry Pi 3 kernel with
# the language model app) and stories15M.i2sm (the model file, about 61 MB).
# The model file is fetched only the first time the language model is started,
# checked against the release's SHA256SUMS like every other file, and kept in
# $I2S_HOME/models/ under its checksum, so later releases with the same model
# do not download it again.
#
# From v0.6 a release also carries llm-asm-pi3.img: the same language model
# app written by hand in ARM64 assembly, on the same kernel and with the same
# model file.
#
# From v0.7 a release also carries chat-k230.img (the K230 kernel with the chat
# app) and chat-models.txt (the models offered for it). The model files are not
# release files: each comes from Hugging Face the first time it is chosen, is
# checked against the SHA-256 in chat-models.txt and kept in $I2S_HOME/models/.
# A GGUF file of your own can be used too; its path is remembered.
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
QEMU="${I2S_QEMU:-qemu-system-aarch64}"               # ARM64 target
QEMU_RISCV="${I2S_QEMU_RISCV:-qemu-system-riscv64}"   # RISC-V target
QEMU_H616="${I2S_QEMU_H616:-}"                        # Orange Pi Zero 2 target (see above)
ASSETS=(system.img SHA256SUMS manifest.txt)
# Fetched when the release's SHA256SUMS lists them: run.sh from v0.1 on,
# system-riscv64.img (the RISC-V K230 image) from v0.2 on, sdcard-h616.img
# (the Orange Pi Zero 2 SD card image) from v0.3 on.
OPTIONAL_ASSETS=(run.sh system-riscv64.img sdcard-h616.img llm-pi3.img llm-asm-pi3.img chat-k230.img chat-models.txt)
HF_BASE="${I2S_HF_BASE:-https://huggingface.co}"     # chat model downloads (overridable for tests)
MODEL_MAX=1073737728                                  # largest chat model file (1 GiB - 4 KiB)
# The model file: listed in SHA256SUMS from v0.5, downloaded on first use only.
MODEL_ASSET=stories15M.i2sm
# The Termux build of the patched QEMU: fetched and checked only where it can run.
QEMU_ASSET=qemu-system-aarch64-i2s
TARGET=""
CHAT_MODEL="${I2S_CHAT_MODEL:-}"
SELF_UPDATE=1; [ -n "${I2S_NO_SELF_UPDATE:-}" ] && SELF_UPDATE=0
ORIG_ARGS=("$@")
LATEST=""

say()  { printf '%s\n' "$*"; }
warn() { printf 'run.sh: %s\n' "$*" >&2; }
die()  { warn "$*"; exit 1; }

usage() { sed -n '2,/^# Options combine/p' "$0" | sed 's/^# \{0,1\}//'; }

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
    --target|-t) shift; [ $# -gt 0 ] || die "--target needs arm64, riscv64, h616, llm, asm or chat"; TARGET="$1" ;;
    --target=*) TARGET="${1#--target=}" ;;
    --model) shift; [ $# -gt 0 ] || die "--model needs a model id or the path of a GGUF file"; CHAT_MODEL="$1" ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (see bash run.sh --help)" ;;
  esac
  shift
done

case "$(printf '%s' "$TARGET" | tr 'A-Z' 'a-z')" in
  "") ;;
  arm64|arm|aarch64|pi|pi3|rpi3|raspi3b|1) TARGET=arm64 ;;
  riscv64|riscv|rv64|risc-v|k230|2) TARGET=riscv64 ;;
  h616|orangepi|orangepi-zero2|orange|opi|zero2|opiz2|3) TARGET=h616 ;;
  llm|model|story|stories|lm|4) TARGET=llm ;;
  asm|llm-asm|llmasm|assembly|5) TARGET=llm-asm ;;
  chat|qwen|k230-chat|6) TARGET=chat ;;
  *) die "unknown target: $TARGET (use arm64, riscv64, h616, llm, asm or chat)" ;;
esac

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

# check_qemu BINARY MACHINE TERMUX-PACKAGE OTHER-HINT
check_qemu() {
  local q=$1 machine=$2 pkg=$3 hint=$4 out rc
  if ! command -v "$q" >/dev/null 2>&1; then
    if is_termux; then
      die "$q not found. Install it once with: pkg install $pkg"
    fi
    die "$q not found. Install QEMU 11 or later with the $machine machine (for example: $hint)"
  fi
  # First make sure QEMU runs at all. A partly upgraded Termux can leave it unable
  # to load a shared library (seen: libssl.so.4 not found for libspice-server.so).
  out="$("$q" --version 2>&1)" && rc=0 || rc=$?
  if [ "$rc" -ne 0 ]; then
    warn "$q is installed but does not start (exit status $rc). It said:"
    printf '%s\n' "$out" | head -n 5 | sed 's/^/    /' >&2
    if is_termux; then
      die "this usually means Termux packages are out of step. Update them all with: pkg upgrade"
    fi
    die "fix the QEMU installation, then run this again"
  fi
  # Capture the list first: with pipefail, "qemu | grep -q" can fail even when
  # the machine is listed, because grep exits early and QEMU gets SIGPIPE.
  out="$("$q" -machine help 2>&1)" || true
  if ! grep -q "^$machine " <<<"$out"; then
    warn "$q ($(head -n1 <<<"$("$q" --version 2>&1)")) does not list the $machine machine."
    [ "$machine" = orangepi-zero2 ] && die "this QEMU has no orangepi-zero2 machine; it comes from this project's patch (docs/h616.md)"
    if is_termux; then
      die "update QEMU with: pkg upgrade   (the $machine machine needs QEMU 11 or later)"
    fi
    die "a QEMU with the $machine machine is needed (QEMU 11 or later for k230)"
  fi
}

# The release's Termux QEMU is wanted on Termux on ARM64 (or when asked for).
want_qemu_asset() {
  [ -n "${I2S_FETCH_QEMU:-}" ] && return 0
  is_termux && case "$(uname -m)" in aarch64|arm64) true ;; *) false ;; esac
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
# system.img and manifest.txt must be there; every other release file that
# SHA256SUMS lists (run.sh, system-riscv64.img, sdcard-h616.img) must be there
# too and match. The Termux QEMU must be there where want_qemu_asset says so,
# and must match wherever it is present.
verify_dir() {
  local dir=$1 f want got
  [ -f "$dir/SHA256SUMS" ] || { warn "$dir: SHA256SUMS missing"; return 1; }
  for f in system.img manifest.txt "${OPTIONAL_ASSETS[@]}" "$QEMU_ASSET"; do
    want="$(awk -v f="$f" '$2 == f || $2 == "*" f { print $1 }' "$dir/SHA256SUMS")"
    case "$f" in
      system.img|manifest.txt) [ -n "$want" ] || { warn "$dir: no checksum listed for $f"; return 1; } ;;
      "$QEMU_ASSET") [ -n "$want" ] || { [ ! -f "$dir/$f" ] || { warn "$dir: $f is not listed in SHA256SUMS"; return 1; }; continue; }
        [ -f "$dir/$f" ] || want_qemu_asset || continue ;;
      *) [ -n "$want" ] || { [ ! -f "$dir/$f" ] || { warn "$dir: $f is not listed in SHA256SUMS"; return 1; }; continue; } ;;
    esac
    [ -f "$dir/$f" ] || { warn "$dir: $f missing"; return 1; }
    got="$(sha256sum "$dir/$f" | awk '{ print $1 }')"
    [ "$want" = "$got" ] || { warn "$dir: SHA-256 mismatch for $f (expected $want, got $got)"; return 1; }
  done
}

# Targets a release directory provides.
targets_of() {
  local t="arm64"
  [ -f "$1/system-riscv64.img" ] && t="$t riscv64"
  [ -f "$1/sdcard-h616.img" ] && t="$t h616"
  [ -f "$1/llm-pi3.img" ] && t="$t llm"
  [ -f "$1/llm-asm-pi3.img" ] && t="$t llm-asm"
  [ -f "$1/chat-k230.img" ] && t="$t chat"
  printf '%s\n' "$t"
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
  local opt=("${OPTIONAL_ASSETS[@]}")
  want_qemu_asset && opt+=("$QEMU_ASSET")
  for f in "${opt[@]}"; do
    awk -v f="$f" '$2 == f || $2 == "*" f { found = 1 } END { exit !found }' "$stage/SHA256SUMS" || continue
    [ "$f" = "$QEMU_ASSET" ] && say "Downloading the Orange Pi Zero 2 QEMU for Termux (about 31 MB)..."
    if ! curl -fsSL --connect-timeout 10 --max-time 600 --retry 2 \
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
  [ -f "$stage/$QEMU_ASSET" ] && chmod 755 "$stage/$QEMU_ASSET"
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
  elif [ "$latest" = "$cur" ] && ! verify_dir "$HOME_DIR/releases/$cur" 2>/dev/null; then
    # e.g. installed by an older run.sh that did not know every file of this release
    say "Installed $cur is incomplete or damaged; installing it again."
    install_release "$latest" || die "reinstall of $latest failed"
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

# Pick the target: --target, else ask in a terminal, else the last choice,
# else arm64 (what v0.1 always started).
choose_target() {
  local dir=$1 saved="" ans def
  [ -f "$HOME_DIR/target" ] && saved="$(tr -d ' \n' < "$HOME_DIR/target")"
  case "$saved" in arm64|riscv64|h616|llm|llm-asm|chat) ;; *) saved="" ;; esac
  if [ -z "$TARGET" ]; then
    if [ -t 0 ] && [ -t 1 ] && [ -f "$dir/chat-k230.img" ]; then
      def="${saved:-chat}"
      say ""
      say "Which computer should QEMU start?"
      say "  1) ARM64   Raspberry Pi 3B   (calculator)"
      say "  2) RISC-V  Kendryte K230     (calculator)"
      say "  3) ARM64   Orange Pi Zero 2  (calculator)"
      say "  4) ARM64   Raspberry Pi 3B   (story, C)"
      say "  5) ARM64   Raspberry Pi 3B   (story, asm)"
      say "  6) RISC-V  Kendryte K230     (chat with a"
      say "                               small model)"
      printf 'Choose 1, 2, 3, 4, 5 or 6 [%s]: ' "$(case "$def" in arm64) echo 1 ;; riscv64) echo 2 ;; h616) echo 3 ;; llm) echo 4 ;; llm-asm) echo 5 ;; *) echo 6 ;; esac)"
      read -r ans || ans=""
      case "$ans" in
        "") TARGET="$def" ;;
        1|arm64|arm|pi|pi3) TARGET=arm64 ;;
        2|riscv64|riscv|k230) TARGET=riscv64 ;;
        3|h616|orangepi|zero2) TARGET=h616 ;;
        4|llm|model|story) TARGET=llm ;;
        5|asm|llm-asm) TARGET=llm-asm ;;
        6|chat|qwen) TARGET=chat ;;
        *) die "please answer 1, 2, 3, 4, 5 or 6" ;;
      esac
    elif [ -t 0 ] && [ -t 1 ] && [ -f "$dir/llm-asm-pi3.img" ]; then
      def="${saved:-llm-asm}"; [ "$def" = chat ] && def=llm-asm
      say ""
      say "Which computer should QEMU start?"
      say "  1) ARM64   Raspberry Pi 3B        (integer calculator, v0.1)"
      say "  2) RISC-V  Kendryte K230          (full-screen floating-point calculator, v0.2)"
      say "  3) ARM64   Orange Pi Zero 2 H616  (full-screen floating-point calculator, v0.3)"
      say "  4) ARM64   Raspberry Pi 3B        (story writer, engine in C, v0.5)"
      say "  5) ARM64   Raspberry Pi 3B        (story writer, engine in hand-written assembly, v0.6)"
      printf 'Choose 1, 2, 3, 4 or 5 [%s]: ' "$(case "$def" in arm64) echo 1 ;; riscv64) echo 2 ;; h616) echo 3 ;; llm) echo 4 ;; *) echo 5 ;; esac)"
      read -r ans || ans=""
      case "$ans" in
        "") TARGET="$def" ;;
        1|arm64|arm|pi|pi3) TARGET=arm64 ;;
        2|riscv64|riscv|k230) TARGET=riscv64 ;;
        3|h616|orangepi|zero2) TARGET=h616 ;;
        4|llm|model|story) TARGET=llm ;;
        5|asm|llm-asm) TARGET=llm-asm ;;
        *) die "please answer 1, 2, 3, 4 or 5" ;;
      esac
    elif [ -t 0 ] && [ -t 1 ] && [ -f "$dir/llm-pi3.img" ]; then
      def="${saved:-llm}"; case "$def" in llm-asm|chat) def=llm ;; esac
      say ""
      say "Which computer should QEMU start?"
      say "  1) ARM64   Raspberry Pi 3B        (integer calculator, v0.1)"
      say "  2) RISC-V  Kendryte K230          (full-screen floating-point calculator, v0.2)"
      say "  3) ARM64   Orange Pi Zero 2 H616  (full-screen floating-point calculator, v0.3)"
      say "  4) ARM64   Raspberry Pi 3B        (language model that writes short stories, v0.5)"
      printf 'Choose 1, 2, 3 or 4 [%s]: ' "$(case "$def" in arm64) echo 1 ;; riscv64) echo 2 ;; h616) echo 3 ;; *) echo 4 ;; esac)"
      read -r ans || ans=""
      case "$ans" in
        "") TARGET="$def" ;;
        1|arm64|arm|pi|pi3) TARGET=arm64 ;;
        2|riscv64|riscv|k230) TARGET=riscv64 ;;
        3|h616|orangepi|zero2) TARGET=h616 ;;
        4|llm|model|story) TARGET=llm ;;
        *) die "please answer 1, 2, 3 or 4" ;;
      esac
    elif [ -t 0 ] && [ -t 1 ] && [ -f "$dir/sdcard-h616.img" ]; then
      def="${saved:-h616}"; case "$def" in llm|llm-asm|chat) def=h616 ;; esac
      say ""
      say "Which computer should QEMU start?"
      say "  1) ARM64   Raspberry Pi 3B        (integer calculator, v0.1)"
      say "  2) RISC-V  Kendryte K230          (full-screen floating-point calculator, v0.2)"
      say "  3) ARM64   Orange Pi Zero 2 H616  (full-screen floating-point calculator, v0.3)"
      printf 'Choose 1, 2 or 3 [%s]: ' "$(case "$def" in arm64) echo 1 ;; riscv64) echo 2 ;; *) echo 3 ;; esac)"
      read -r ans || ans=""
      case "$ans" in
        "") TARGET="$def" ;;
        1|arm64|arm|pi|pi3) TARGET=arm64 ;;
        2|riscv64|riscv|k230) TARGET=riscv64 ;;
        3|h616|orangepi|zero2) TARGET=h616 ;;
        *) die "please answer 1, 2 or 3" ;;
      esac
    elif [ -t 0 ] && [ -t 1 ] && [ -f "$dir/system-riscv64.img" ]; then
      def="${saved:-riscv64}"; case "$def" in h616|llm|llm-asm|chat) def=riscv64 ;; esac
      say ""
      say "Which computer should QEMU start?"
      say "  1) ARM64   Raspberry Pi 3B  (integer calculator, v0.1 design)"
      say "  2) RISC-V  Kendryte K230    (full-screen floating-point calculator)"
      printf 'Choose 1 or 2 [%s]: ' "$([ "$def" = arm64 ] && echo 1 || echo 2)"
      read -r ans || ans=""
      case "$ans" in
        "") TARGET="$def" ;;
        1|arm64|arm|pi|pi3) TARGET=arm64 ;;
        2|riscv64|riscv|k230) TARGET=riscv64 ;;
        *) die "please answer 1 or 2" ;;
      esac
    else
      TARGET="${saved:-arm64}"
    fi
  fi
  printf '%s\n' "$TARGET" > "$HOME_DIR/target"
}

# fetch_model DIR TAG: print the path of the verified model file for this release,
# downloading it into $HOME_DIR/models on first use. Returns 1 if not possible.
fetch_model() {
  local dir=$1 tag=$2 want got m
  want="$(awk -v f="$MODEL_ASSET" '$2 == f || $2 == "*" f { print $1 }' "$dir/SHA256SUMS")"
  [ -n "$want" ] || { warn "$tag lists no model file ($MODEL_ASSET) in SHA256SUMS"; return 1; }
  m="$HOME_DIR/models/${MODEL_ASSET%.i2sm}-${want:0:16}.i2sm"
  if [ -f "$m" ]; then
    got="$(sha256sum "$m" | awk '{ print $1 }')"
    [ "$got" = "$want" ] && { printf '%s\n' "$m"; return 0; }
    warn "the stored model file failed its SHA-256 check; fetching it again"
    rm -f "$m"
  fi
  if [ "$MODE" = offline ]; then
    warn "the model file is not downloaded yet. Run bash run.sh online once (about 61 MB)."
    return 1
  fi
  need curl curl
  mkdir -p "$HOME_DIR/models" || return 1
  say "Downloading the language model file $MODEL_ASSET for $tag (about 61 MB, only this once)..." >&2
  if ! curl -fSL --connect-timeout 10 --max-time 1800 --retry 2 --progress-bar \
       -o "$m.part" "$BASE_URL/$REPO/releases/download/$tag/$MODEL_ASSET"; then
    rm -f "$m.part"; warn "download of $MODEL_ASSET failed"; return 1
  fi
  got="$(sha256sum "$m.part" | awk '{ print $1 }')"
  if [ "$got" != "$want" ]; then
    rm -f "$m.part"; warn "$MODEL_ASSET failed verification (expected $want, got $got); not used"; return 1
  fi
  mv -f "$m.part" "$m" && say "Model file verified (SHA-256) and stored in $HOME_DIR/models." >&2
  printf '%s\n' "$m"
}

# ---------------------------------------------------------------- v0.7 chat models

# file_size FILE: bytes (stat differs between systems; wc -c works everywhere)
file_size() { wc -c < "$1" | tr -d ' '; }
mb() { echo $(( ($1 + 500000) / 1000000 )); }
commas() { printf '%s\n' "$1" | sed ':a;s/\B[0-9]\{3\}\>/,&/;ta'; }
# chat_ok FILE SHA: the file was checked when it was stored (marker with size
# and time), so the menu needs no 600 MB checksum run every time
chat_ok() {
  local f=$1 sha=$2
  [ -f "$f" ] && [ -f "$f.ok" ] || return 1
  [ "$(cat "$f.ok")" = "$sha $(file_size "$f") $(date -r "$f" +%s 2>/dev/null)" ]
}
mark_ok() { printf '%s %s %s\n' "$2" "$(file_size "$1")" "$(date -r "$1" +%s 2>/dev/null)" > "$1.ok"; }

# chat_download LIST-LINE: print the path of the verified model file, downloading it once
chat_download() {
  local id name bytes sha path f got
  IFS='|' read -r id name bytes sha path <<<"$1"
  f="$HOME_DIR/models/${path##*/}"
  if chat_ok "$f" "$sha"; then printf '%s\n' "$f"; return 0; fi
  if [ -f "$f" ]; then   # stored before, marker missing: check it once
    got="$(sha256sum "$f" | awk '{ print $1 }')"
    if [ "$got" = "$sha" ]; then mark_ok "$f" "$sha"; printf '%s\n' "$f"; return 0; fi
    warn "the stored $name file failed its SHA-256 check; fetching it again"; rm -f "$f" "$f.ok"
  fi
  if [ "$MODE" = offline ]; then
    warn "$name is not downloaded yet ($(mb "$bytes") MB). Run bash run.sh online once."; return 1
  fi
  need curl curl
  mkdir -p "$HOME_DIR/models" || return 1
  { say "Downloading $name ($(mb "$bytes") MB) from"
    say "Hugging Face, only this once..."
    say "${HF_BASE#https://}/${path%%/resolve/*}"; } >&2
  # -C -: an interrupted download goes on where it stopped
  if ! curl -fL --connect-timeout 15 --max-time 7200 --retry 3 -C - --progress-bar \
       -o "$f.part" "$HF_BASE/$path"; then
    warn "download of $name failed (run bash run.sh again to continue it)"; return 1
  fi
  got="$(sha256sum "$f.part" | awk '{ print $1 }')"
  if [ "$got" != "$sha" ]; then
    rm -f "$f.part"; warn "$name failed verification (expected $sha, got $got); not used"; return 1
  fi
  mv -f "$f.part" "$f" && mark_ok "$f" "$sha"
  { say ""; say "Checksum OK (SHA-256 ${sha:0:8}...${sha: -4})."; say "Saved in ~/.intent-to-silicon/models"; say ""; } >&2
  printf '%s\n' "$f"
}

# check_own_file PATH: a GGUF file that fits the chat's model memory
check_own_file() {
  local f=$1 n
  [ -f "$f" ] && [ -r "$f" ] || { warn "no readable file at $f"; return 1; }
  [ "$(head -c 4 "$f" 2>/dev/null)" = GGUF ] || { warn "$f is not a GGUF file (it does not start with GGUF)"; return 1; }
  n="$(file_size "$f")"
  say "  GGUF file, $(mb "$n") MB: OK"
  [ "$n" -le "$MODEL_MAX" ] || { warn "$f is $(mb "$n") MB; the K230 chat has 1 GB of memory for the model"; return 1; }
  say "  fits in the K230 model memory (1 GB): OK"
}

# choose_chat_model DIR: sets CHAT_FILE and CHAT_NAME
choose_chat_model() {
  local dir=$1 list=() own=() i n line id name bytes sha path f ans saved="" def=1
  while IFS= read -r line; do case "$line" in ""|"#"*) ;; *) list+=("$line") ;; esac; done < "$dir/chat-models.txt"
  [ -f "$HOME_DIR/models/own.list" ] && while IFS= read -r line; do [ -n "$line" ] && own+=("$line"); done < "$HOME_DIR/models/own.list"
  [ -f "$HOME_DIR/chat-model" ] && saved="$(cat "$HOME_DIR/chat-model")"
  local pick="$CHAT_MODEL"
  if [ -z "$pick" ] && [ -t 0 ] && [ -t 1 ]; then
    n=${#list[@]}
    for ((i = 0; i < n; i++)); do IFS='|' read -r id _ <<<"${list[$i]}"; [ "$id" = "$saved" ] && def=$((i + 1)); done
    for ((i = 0; i < ${#own[@]}; i++)); do [ "${own[$i]}" = "$saved" ] && def=$((n + 2 + i)); done
    say ""
    say "Chat on the K230: which model?"
    say ""
    for ((i = 0; i < n; i++)); do
      IFS='|' read -r id name bytes sha path <<<"${list[$i]}"
      printf '  %d) %-23s %4s MB\n' $((i + 1)) "$name" "$(mb "$bytes")"
      f="$HOME_DIR/models/${path##*/}"
      if chat_ok "$f" "$sha"; then say "       downloaded, checksum OK"; else say "       not downloaded yet"; fi
    done
    say "  $((n + 1))) A GGUF file of my own"
    say "       (you type where it is)"
    for ((i = 0; i < ${#own[@]}; i++)); do
      local b="${own[$i]##*/}"
      if [ -f "${own[$i]}" ]; then printf '  %d) %-23s %4s MB\n' $((n + 2 + i)) "${b:0:23}" "$(mb "$(file_size "${own[$i]}")")"
      else printf '  %d) %-23s (file gone)\n' $((n + 2 + i)) "${b:0:23}"; fi
    done
    say ""
    say "Each model file comes from Hugging Face"
    say "once and stays in ~/.intent-to-silicon."
    say ""
    local choices; choices="$(seq -s ', ' 1 $((n + 1 + ${#own[@]})) | sed 's/, \([0-9]*\)$/ or \1/')"
    printf 'Choose %s [%s]: ' "$choices" "$def"
    read -r ans || ans=""
    [ -z "$ans" ] && ans=$def
    case "$ans" in *[!0-9]*) die "please answer with a number" ;; esac
    if [ "$ans" -ge 1 ] && [ "$ans" -le "$n" ]; then pick="$(IFS='|' read -r id _ <<<"${list[$((ans - 1))]}"; echo "$id")"
    elif [ "$ans" -eq $((n + 1)) ]; then
      say ""; say "Where is the GGUF file?"; say "(for example ~/storage/downloads/x.gguf)"
      printf '> '; read -r pick || pick=""
      [ -n "$pick" ] || die "no file given"
    elif [ "$ans" -le $((n + 1 + ${#own[@]})) ]; then pick="${own[$((ans - n - 2))]}"
    else die "please answer a number from 1 to $((n + 1 + ${#own[@]}))"; fi
  fi
  [ -z "$pick" ] && pick="${saved:-}"
  [ -z "$pick" ] && pick="$(IFS='|' read -r id _ <<<"${list[0]}"; echo "$id")"
  # a model id from the list?
  for line in "${list[@]}"; do
    IFS='|' read -r id name bytes sha path <<<"$line"
    if [ "$id" = "$pick" ]; then
      CHAT_FILE="$(chat_download "$line")" || return 1
      CHAT_NAME="$name"
      printf '%s\n' "$id" > "$HOME_DIR/chat-model"
      return 0
    fi
  done
  # else a file of one's own
  case "$pick" in "~/"*) pick="$HOME/${pick#\~/}" ;; esac
  case "$pick" in /*) ;; *) pick="$PWD/$pick" ;; esac
  say ""; say "Checking the file..."
  check_own_file "$pick" || return 1
  say ""
  say "The chat program checks the rest when it"
  say "starts: Qwen2, Qwen3 or Llama layout,"
  say "weights in Q8_0, Q4_0 or F16."
  mkdir -p "$HOME_DIR/models"
  if ! grep -qxF "$pick" "$HOME_DIR/models/own.list" 2>/dev/null; then
    printf '%s\n' "$pick" >> "$HOME_DIR/models/own.list"
    n=0; while IFS= read -r line; do case "$line" in ""|"#"*) ;; *) n=$((n + 1)) ;; esac; done < "$dir/chat-models.txt"
    say ""; say "Saved as model $((n + 1 + $(grep -c . "$HOME_DIR/models/own.list"))) in the list for next time."
  fi
  printf '%s\n' "$pick" > "$HOME_DIR/chat-model"
  CHAT_FILE="$pick"; CHAT_NAME="$(basename "$pick" .gguf)"; CHAT_NAME="${CHAT_NAME:0:22}"
}

launch() {
  local cur dir
  cur="$(link_target current || true)"
  [ -n "$cur" ] || die "no release installed. Run bash run.sh while online."
  dir="$HOME_DIR/releases/$cur"
  verify_dir "$dir" || die "installed $cur failed its SHA-256 check. Try: bash run.sh --rollback"
  choose_target "$dir"
  if [ "$TARGET" = h616 ]; then
    [ -f "$dir/sdcard-h616.img" ] || die "$cur has no Orange Pi Zero 2 image (it arrived in v0.3). Use --target arm64 or riscv64, or update."
    local q="$QEMU_H616"
    if [ -z "$q" ]; then
      if [ -x "$dir/$QEMU_ASSET" ]; then
        q="$dir/$QEMU_ASSET"
        # The bundled QEMU uses the shared libraries of Termux's own QEMU package.
        if is_termux && ! command -v qemu-system-aarch64 >/dev/null 2>&1; then
          die "the Orange Pi QEMU needs Termux's QEMU libraries. Install them once with: pkg install qemu-system-aarch64-headless"
        fi
      else
        q="$QEMU"
      fi
    fi
    check_qemu "$q" orangepi-zero2 qemu-system-aarch64-headless \
      "build QEMU 11.1.4 with qemu/patches (docs/h616.md) and set I2S_QEMU_H616"
    # QEMU needs a writable SD card image; the release copy stays untouched.
    mkdir -p "$HOME_DIR/run" && cp -f "$dir/sdcard-h616.img" "$HOME_DIR/run/sdcard-h616.img" \
      || die "cannot copy the SD card image to $HOME_DIR/run"
    say "Intent to Silicon $cur, Orange Pi Zero 2 (Allwinner H616)  ($(wc -c < "$dir/sdcard-h616.img" | tr -d ' ') byte SD card image, QEMU machine orangepi-zero2)"
    [ "$q" = "$dir/$QEMU_ASSET" ] && say "QEMU: the Orange Pi build that came with $cur"
    say "Quit the calculator with: exit   (or press Ctrl-A then X to stop QEMU). Help: ?"
    say ""
    exec "$q" -M orangepi-zero2 -nographic -no-reboot \
      -drive "file=$HOME_DIR/run/sdcard-h616.img,if=sd,format=raw"
  fi
  if [ "$TARGET" = llm ] || [ "$TARGET" = llm-asm ]; then
    local img=llm-pi3.img engine="engine in C" model
    if [ "$TARGET" = llm-asm ]; then
      img=llm-asm-pi3.img; engine="engine in hand-written assembly"
      [ -f "$dir/$img" ] || die "$cur has no assembly language model image (it arrived in v0.6). Choose another target, or update."
    fi
    [ -f "$dir/llm-pi3.img" ] || die "$cur has no language model image (it arrived in v0.5). Choose another target, or update."
    check_qemu "$QEMU" raspi3b qemu-system-aarch64-headless "apt install qemu-system-arm"
    model="$(fetch_model "$dir" "$cur")" || die "cannot start the language model without its model file"
    say "Intent to Silicon $cur, ARM64 Raspberry Pi 3, language model, $engine  ($(wc -c < "$dir/$img" | tr -d ' ') byte image + $(wc -c < "$model" | tr -d ' ') byte model file, QEMU machine raspi3b)"
    say "Type the start of a story and press Enter. /help lists the settings, /quit stops (or press Ctrl-A then X)."
    say ""
    exec "$QEMU" -M raspi3b -kernel "$dir/$img" \
      -device "loader,file=$model,addr=0x08000000,force-raw=on" -nographic -no-reboot
  fi
  if [ "$TARGET" = chat ]; then
    [ -f "$dir/chat-k230.img" ] && [ -f "$dir/chat-models.txt" ] || die "$cur has no K230 chat (it arrived in v0.7). Choose another target, or update."
    check_qemu "$QEMU_RISCV" k230 qemu-system-riscv64-headless "apt install qemu-system-misc, if it is version 11 or later"
    CHAT_FILE=""; CHAT_NAME=""
    choose_chat_model "$dir" || die "cannot start the chat without a model file"
    local size; size="$(file_size "$CHAT_FILE")"
    [ "$size" -le "$MODEL_MAX" ] || die "$CHAT_FILE is too big for the chat (largest: 1 GB)"
    # the model's display name goes on the page before the file (offset 16)
    mkdir -p "$HOME_DIR/run" && printf '%s\0' "${CHAT_NAME:0:40}" > "$HOME_DIR/run/chat-name.bin" || die "cannot write to $HOME_DIR/run"
    say ""
    say "Starting the K230 chat:"
    say "$(commas "$(file_size "$dir/chat-k230.img")") byte program + $(mb "$size") MB model,"
    say "QEMU machine k230. /quit stops it (or Ctrl-A then X)."
    say ""
    exec "$QEMU_RISCV" -M k230 -bios "$dir/chat-k230.img" \
      -device "loader,file=$CHAT_FILE,addr=0x40001000,force-raw=on" \
      -device "loader,addr=0x40000000,data=$size,data-len=8" \
      -device "loader,file=$HOME_DIR/run/chat-name.bin,addr=0x40000010,force-raw=on" \
      -nographic -no-reboot
  fi
  if [ "$TARGET" = riscv64 ]; then
    [ -f "$dir/system-riscv64.img" ] || die "$cur has no RISC-V image (RISC-V arrived in v0.2). Use --target arm64, or update."
    check_qemu "$QEMU_RISCV" k230 qemu-system-riscv64-headless "apt install qemu-system-misc, if it is version 11 or later"
    say "Intent to Silicon $cur, RISC-V K230  ($(wc -c < "$dir/system-riscv64.img" | tr -d ' ') byte image, QEMU machine k230)"
    say "Quit the calculator with: exit   (or press Ctrl-A then X to stop QEMU). Help: ?"
    say ""
    exec "$QEMU_RISCV" -M k230 -bios "$dir/system-riscv64.img" -nographic -no-reboot
  fi
  check_qemu "$QEMU" raspi3b qemu-system-aarch64-headless "apt install qemu-system-arm"
  say "Intent to Silicon $cur, ARM64 Raspberry Pi 3  ($(wc -c < "$dir/system.img" | tr -d ' ') byte image, QEMU machine raspi3b)"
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
      say "$d  ($(targets_of "$HOME_DIR/releases/$d"))$mark"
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
