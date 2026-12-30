#!/usr/bin/env bash
# delivery_test.sh - exercise run.sh's install, update, verification, offline
# and rollback paths against real release files built from this source.
#
# Releases v0.1 and v0.2 are real builds (the image prints its own version),
# served by tests/release_server.py in the same URL layout as github.com.
# Each launch really boots the downloaded image in QEMU and runs a calculation.
#
# All three targets are exercised: ARM64 (raspi3b), from v0.2 RISC-V (k230),
# and from v0.3 the Orange Pi Zero 2 (orangepi-zero2, this project's QEMU machine).
#
# Usage: tests/delivery_test.sh [qemu-system-aarch64 path] [extra qemu args...]
# The RISC-V QEMU is $I2S_QEMU_RISCV, or qemu-system-riscv64 next to the
# AArch64 one, or qemu-system-riscv64 on PATH. The Orange Pi QEMU is
# $I2S_QEMU_H616, or the AArch64 QEMU if it lists orangepi-zero2.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QEMU_BIN="${1:-qemu-system-aarch64}"; shift || true
# absolute path, because the wrapper below has the same name and goes first in PATH
QEMU_BIN="$(command -v "$QEMU_BIN")" || { echo "delivery_test.sh: QEMU not found" >&2; exit 1; }
QEMU_EXTRA=("$@")
W="$(mktemp -d)"
SERVER_PID=""
cleanup() { [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
OUTDIR="${DELIVERY_OUT:-$ROOT/tests/results/latest}"
mkdir -p "$OUTDIR"
LOG="$OUTDIR/delivery.log"; : > "$LOG"

# qemu wrapper so run.sh's plain command line works with any QEMU install
mkdir -p "$W/bin"
{ echo '#!/usr/bin/env bash'; printf 'exec %q' "$QEMU_BIN"; for a in "${QEMU_EXTRA[@]}"; do printf ' %q' "$a"; done; echo ' "$@"'; } > "$W/bin/qemu-system-aarch64"
chmod +x "$W/bin/qemu-system-aarch64"
RV_BIN="${I2S_QEMU_RISCV:-}"
[ -z "$RV_BIN" ] && [ -x "$(dirname "$QEMU_BIN")/qemu-system-riscv64" ] && RV_BIN="$(dirname "$QEMU_BIN")/qemu-system-riscv64"
RV_BIN="$(command -v "${RV_BIN:-qemu-system-riscv64}")" || { echo "delivery_test.sh: qemu-system-riscv64 not found" >&2; exit 1; }
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$RV_BIN" > "$W/bin/qemu-system-riscv64"
chmod +x "$W/bin/qemu-system-riscv64"
unset I2S_QEMU_RISCV
H6_BIN="${I2S_QEMU_H616:-$QEMU_BIN}"
H6_BIN="$(command -v "$H6_BIN")" && "$H6_BIN" -machine help 2>/dev/null | grep -q '^orangepi-zero2 ' \
  || { echo "delivery_test.sh: no QEMU with the orangepi-zero2 machine (set I2S_QEMU_H616)" >&2; exit 1; }
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$H6_BIN" > "$W/bin/qemu-h616"
chmod +x "$W/bin/qemu-h616"
unset I2S_QEMU_H616 I2S_FETCH_QEMU
# checksums over the release files present in a directory
sums() { (cd "$1" && sha256sum $(for f in system.img system-riscv64.img sdcard-h616.img manifest.txt run.sh qemu-system-aarch64-i2s llm-pi3.img llm-asm-pi3.img stories15M.i2sm chat-k230.img chat-models.txt; do [ -f "$f" ] && echo "$f"; done) > SHA256SUMS); }

# flip one byte (XOR 0xFF) so the file really changes
flip() { python3 -I -c 'import sys; p,o=sys.argv[1],int(sys.argv[2]); b=bytearray(open(p,"rb").read()); b[o]^=0xFF; open(p,"wb").write(b)' "$1" "$2"; }

# --- build two real releases
build_release() {   # version
  local v=$1; local src="$W/src-$v"
  mkdir -p "$src"
  (cd "$ROOT" && tar --exclude=./build --exclude=./.git -cf - .) | tar -xf - -C "$src"
  echo "$v" > "$src/VERSION"
  (cd "$src" && ./build.sh >/dev/null && scripts/make_release.sh build "$W/srv/v$v" >/dev/null) || { echo "build of $v failed"; exit 1; }
  # laid out like the real v0.1-v0.4 releases: no language model image (v0.12-llm below adds it)
  rm -f "$W/srv/v$v/llm-pi3.img" "$W/srv/v$v/llm-asm-pi3.img" "$W/srv/v$v/chat-k230.img" "$W/srv/v$v/chat-models.txt"
  sed -i '/^llm_/d; /^chat_/d; s/^targets=arm64 riscv64 h616.*$/targets=arm64 riscv64 h616/' "$W/srv/v$v/manifest.txt"; sums "$W/srv/v$v"
}
mkdir -p "$W/srv"
build_release 0.1
build_release 0.2
# v0.3 corrupt: one byte of the image changed after the checksums were made
mkdir -p "$W/srv/v0.3-corrupt"; cp "$W/srv/v0.2/"* "$W/srv/v0.3-corrupt/"
sed -i 's/^tag=v0.2$/tag=v0.3-corrupt/' "$W/srv/v0.3-corrupt/manifest.txt"
sums "$W/srv/v0.3-corrupt"
flip "$W/srv/v0.3-corrupt/system.img" 100
# v0.4 good files, but the server will drop the connection mid-image
mkdir -p "$W/srv/v0.4"; cp "$W/srv/v0.2/"* "$W/srv/v0.4/"
sed -i 's/^tag=v0.2$/tag=v0.4/' "$W/srv/v0.4/manifest.txt"
sums "$W/srv/v0.4"
# v0.5 carries a newer launcher (its "Checking GitHub" line names v0.5)
mkrel() {   # new-tag from-tag : copy a release under a new tag, checksums redone
  mkdir -p "$W/srv/$1"; cp "$W/srv/$2/"* "$W/srv/$1/"
  sed -i "s/^tag=$2\$/tag=$1/" "$W/srv/$1/manifest.txt"
  sums "$W/srv/$1"
}
mkdir -p "$W/srv/v0.5"; cp "$W/srv/v0.2/"* "$W/srv/v0.5/"
sed -i 's/Checking GitHub for/Checking GitHub (launcher v0.5) for/' "$W/srv/v0.5/run.sh"
sed -i 's/^tag=v0.2$/tag=v0.5/' "$W/srv/v0.5/manifest.txt"
sums "$W/srv/v0.5"
# v0.6: its run.sh was changed after the checksums were made
mkrel v0.6 v0.5; echo 'echo tampered' >> "$W/srv/v0.6/run.sh"
# v0.7-old: laid out like v0.1-rc1, with no run.sh in the release
mkdir -p "$W/srv/v0.7-old"; cp "$W/srv/v0.2/system.img" "$W/srv/v0.2/manifest.txt" "$W/srv/v0.7-old/"
sed -i 's/^tag=v0.2$/tag=v0.7-old/' "$W/srv/v0.7-old/manifest.txt"
(cd "$W/srv/v0.7-old" && sha256sum system.img manifest.txt > SHA256SUMS)

# v0.8-rvcorrupt: ARM64 image fine, RISC-V image changed after the checksums
mkrel v0.8-rvcorrupt v0.2; flip "$W/srv/v0.8-rvcorrupt/system-riscv64.img" 300
# v0.9-qemu: carries the Orange Pi QEMU as a release file, as v0.3 does for Termux
# (here a wrapper around the test QEMU that marks its use in the output)
mkdir -p "$W/srv/v0.9-qemu"; cp "$W/srv/v0.2/"* "$W/srv/v0.9-qemu/"
sed -i 's/^tag=v0.2$/tag=v0.9-qemu/' "$W/srv/v0.9-qemu/manifest.txt"
printf '#!/usr/bin/env bash\ncase " $* " in *" -drive "*) echo "[bundled orangepi QEMU]" >&2 ;; esac\nexec %q "$@"\n' "$H6_BIN" > "$W/srv/v0.9-qemu/qemu-system-aarch64-i2s"
sums "$W/srv/v0.9-qemu"
# v0.10-qemubad: its QEMU file was changed after the checksums were made
mkrel v0.10-qemubad v0.9-qemu; echo '# changed' >> "$W/srv/v0.10-qemubad/qemu-system-aarch64-i2s"
# v0.11-h6corrupt: the Orange Pi SD card image changed after the checksums
mkrel v0.11-h6corrupt v0.2; flip "$W/srv/v0.11-h6corrupt/sdcard-h616.img" 9000
# v0.12-llm: a v0.5-layout release with the language model image and a model file
# (a small model with pseudo-random weights stands in for the 61 MB stories15M)
mkrel v0.12-llm v0.2
cp "$W/src-0.2/build/out/llm-pi3.img" "$W/srv/v0.12-llm/"
python3 -I - "$ROOT" "$W" <<'EOF' || { echo "test model failed"; exit 1; }
import sys
sys.path.insert(0, sys.argv[1] + "/tests/llm")
import run_tests_llm as T
ck = sys.argv[2] + "/m.bin"
T.random_checkpoint(ck, 64, 172, 5, 8, 4, 512, 512, "delivery")
T.truncated_tokenizer(sys.argv[1] + "/llm/tokenizer.bin", ck + ".tok", 512)
T.pack(ck, ck + ".tok", "delivery-test", sys.argv[2] + "/srv/v0.12-llm/stories15M.i2sm")
EOF
sums "$W/srv/v0.12-llm"
# v0.13-llmbad: its model file was changed after the checksums were made
mkrel v0.13-llmbad v0.12-llm; flip "$W/srv/v0.13-llmbad/stories15M.i2sm" 5000
# v0.14-llm: same model file as v0.12-llm (it must not be downloaded again)
mkrel v0.14-llm v0.12-llm
# v0.15-asm: a v0.6-layout release, adding the assembly engine image (same model file)
mkrel v0.15-asm v0.14-llm
cp "$W/src-0.2/build/out/llm-asm-pi3.img" "$W/srv/v0.15-asm/"; sums "$W/srv/v0.15-asm"
# v0.16-chat: a v0.7-layout release, adding the K230 chat image and its model list. The
# models are stand-ins (the real Qwen2 tokenizer, tiny random weights) served in Hugging
# Face's URL layout by the same test server; the real Qwen files are tested in tests/k230chat.
VOCAB="${I2S_CHAT_VOCAB:-$W/ggml-vocab-qwen2.gguf}"
VOCAB_SHA=44c2f46b715f585c6ab513970e8a006bfa5badd6108560054921cf598d154d8c
[ -f "$VOCAB" ] || curl -fsSL -o "$VOCAB" https://raw.githubusercontent.com/ggml-org/llama.cpp/627e27c65c9c6aa9f737683cecba7d93dff4b99b/models/ggml-vocab-qwen2.gguf
[ "$(sha256sum "$VOCAB" | awk '{print $1}')" = "$VOCAB_SHA" ] || { echo "ggml-vocab-qwen2.gguf: wrong SHA-256"; exit 1; }
python3 -I "$ROOT/tests/k230chat/make_test_models.py" "$VOCAB" "$W/tm" >/dev/null || { echo "chat test models failed"; exit 1; }
mkdir -p "$W/srv/hf/test/tiny-GGUF" "$W/srv/hf/test/tiny3-GGUF" "$W/srv/hf/test/bad-GGUF"
cp "$W/tm/tiny.gguf" "$W/srv/hf/test/tiny-GGUF/"; cp "$W/tm/tiny-qwen3.gguf" "$W/srv/hf/test/tiny3-GGUF/"
cp "$W/tm/tiny.gguf" "$W/srv/hf/test/bad-GGUF/bad.gguf"; flip "$W/srv/hf/test/bad-GGUF/bad.gguf" 7000
mline() { printf '%s|%s|%s|%s|%s\n' "$1" "$2" "$(wc -c < "$3" | tr -d ' ')" "$(sha256sum "$3" | awk '{print $1}')" "$4"; }
mkrel v0.16-chat v0.15-asm
cp "$W/src-0.2/build/out/chat-k230.img" "$W/srv/v0.16-chat/"
{ echo "# test list"
  mline tiny "Tiny test" "$W/tm/tiny.gguf" test/tiny-GGUF/resolve/main/tiny.gguf
  mline tiny3 "Tiny Qwen3 test" "$W/tm/tiny-qwen3.gguf" test/tiny3-GGUF/resolve/main/tiny-qwen3.gguf
  mline bad "Changed file" "$W/tm/tiny.gguf" test/bad-GGUF/resolve/main/bad.gguf; } > "$W/srv/v0.16-chat/chat-models.txt"
sed -i 's/^targets=.*/& chat/' "$W/srv/v0.16-chat/manifest.txt"; sums "$W/srv/v0.16-chat"

PORT=$((20000 + RANDOM % 20000))
start_server() {
  python3 -I "$ROOT/tests/release_server.py" "$W/srv" "$PORT" & SERVER_PID=$!
  for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && return; sleep 0.1; done
}
stop_server() { kill "$SERVER_PID" 2>/dev/null; wait "$SERVER_PID" 2>/dev/null; SERVER_PID=""; }
latest() { echo "$1" > "$W/srv/LATEST"; }

export I2S_HOME="$W/home" I2S_BASE_URL="http://127.0.0.1:$PORT" I2S_REPO="test/intent-to-silicon" I2S_HF_BASE="http://127.0.0.1:$PORT"
export PATH="$W/bin:$PATH"

# The launcher is a copy, as on a phone, because run.sh may replace itself.
LAUNCHER="$W/phone/run.sh"; mkdir -p "$W/phone"; cp "$ROOT/run.sh" "$LAUNCHER"
# run.sh with the calculator driven over its console: wait, compute, exit
run() {   # args... ; output in $OUT, status in $RC
  OUT="$( (sleep 1.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | timeout 30 bash "$LAUNCHER" "$@" 2>&1)"
  RC=$?
  printf '\n===== bash run.sh %s (exit %s)\n%s\n' "$*" "$RC" "$OUT" >> "$LOG"
}
pass=0; fail=0
check() {   # name, condition-command...   or   name, 'condition string'
  # A condition with && or ! must be one quoted string: unquoted, the shell
  # would apply only the first part to the check and run the rest outside it.
  local name=$1; shift
  local ok=1
  if [ $# -eq 1 ]; then eval "$1" || ok=0; else "$@" || ok=0; fi
  if [ "$ok" = 1 ]; then echo "[PASS] delivery  $name"; pass=$((pass+1)); else echo "[FAIL] delivery  $name"; fail=$((fail+1)); fi
}
has() { grep -qF -- "$1" <<<"$OUT"; }
current() { basename "$(readlink "$I2S_HOME/current" 2>/dev/null)"; }
previous() { basename "$(readlink "$I2S_HOME/previous" 2>/dev/null)"; }
booted() { has "Intent to Silicon v$1" && has "400" && has "System halted."; }
staging_clean() { [ -z "$(ls -A "$I2S_HOME/staging" 2>/dev/null)" ]; }

start_server

latest v0.1; run
check "first-time install downloads and verifies v0.1" has "Installed v0.1 (SHA-256 verified)."
check "first-time install boots v0.1 and computes 25 * 16 = 400" booted 0.1
check "current release is v0.1" [ "$(current)" = v0.1 ]

before="$(stat -c %Y "$I2S_HOME/releases/v0.1/system.img")"
run
check "no update available: reports up to date" has "Up to date (v0.1)."
check "no update available: nothing downloaded again" [ "$before" = "$(stat -c %Y "$I2S_HOME/releases/v0.1/system.img")" ]
check "no update available: boots v0.1" booted 0.1

latest v0.2; run
check "newer release found and installed" has "Update available: v0.1 -> v0.2."
check "newer release boots and prints v0.2" booted 0.2
check "previous release kept as v0.1" '[ "$(previous)" = v0.1 ] && [ -f "$I2S_HOME/releases/v0.1/system.img" ]'

latest v0.3-corrupt; run
check "corrupt image rejected by SHA-256" has "SHA-256 mismatch for system.img"
check "corrupt release not installed" [ ! -e "$I2S_HOME/releases/v0.3-corrupt" ]
check "after rejection, still boots v0.2" booted 0.2
check "after rejection, staging area is clean" staging_clean

latest v0.4; echo "v0.4/system.img 5000" > "$W/srv/CUT"; run
check "interrupted download detected" has "download of system.img for v0.4 failed"
check "interrupted release not installed" [ ! -e "$I2S_HOME/releases/v0.4" ]
check "after interruption, still boots v0.2" 'booted 0.2 && [ "$(current)" = v0.2 ]'
check "after interruption, no partial files left" staging_clean
rm -f "$W/srv/CUT"

stop_server
run
check "offline: falls back to the installed release" has "Offline or GitHub unreachable; using installed v0.2."
check "offline: boots v0.2" booted 0.2
run --offline
check "--offline boots without going online" 'booted 0.2 && ! has "Checking GitHub"'

run --rollback
check "rollback switches v0.2 -> v0.1" has "Rolled back: v0.2 -> v0.1."
check "rollback boots v0.1" 'booted 0.1 && [ "$(current)" = v0.1 ] && [ "$(previous)" = v0.2 ]'
run --use v0.2
check "--use switches to an installed release" 'booted 0.2 && [ "$(current)" = v0.2 ]'
OUT="$(bash "$LAUNCHER" --list 2>&1)"
check "--list shows both releases" 'grep -q "^v0.1 .*(previous)$" <<<"$OUT" && grep -q "^v0.2 .*(current)$" <<<"$OUT"'

flip "$I2S_HOME/releases/v0.2/system.img" 200
run --offline
check "tampered installed image refused at launch" 'has "installed v0.2 failed its SHA-256 check" && ! has "Intent to Silicon v0.2"'
run --rollback
check "rollback recovers from a tampered current release" booted 0.1

# A QEMU that keeps writing after the raspi3b line (as on a slow phone) must not
# fail the machine check: with pipefail, "qemu -machine help | grep -q" did.
cat > "$W/bin/slow-qemu" <<EOS
#!/usr/bin/env bash
if [ "\$*" = "-machine help" ]; then
  "$W/bin/qemu-system-aarch64" -machine help; sleep 0.3
  for i in \$(seq 3000); do echo "filler\$i  filler machine"; done
  exit 0
fi
exec "$W/bin/qemu-system-aarch64" "\$@"
EOS
chmod +x "$W/bin/slow-qemu"
I2S_QEMU="$W/bin/slow-qemu" run --offline
check "machine check passes when QEMU keeps writing after raspi3b" 'booted 0.1 && ! has "raspi3b machine"'

# A QEMU that cannot start (as on the first Android test: a missing shared library)
# must be reported as such, with QEMU's own error, not as "no raspi3b machine".
printf '#!/bin/sh\necho "CANNOT LINK EXECUTABLE \\"qemu-system-aarch64\\": library \\"libssl.so.4\\" not found" >&2\nexit 1\n' > "$W/bin/broken-qemu"
chmod +x "$W/bin/broken-qemu"
I2S_QEMU="$W/bin/broken-qemu" run --offline
check "QEMU that fails to start is reported with its own error" 'has "does not start" && has '\''library "libssl.so.4" not found'\'' && ! has "raspi3b machine" && [ "$RC" -ne 0 ]'

# ---- launcher self-update (v0.1 final-release requirement)
start_server
latest v0.5; run --no-self-update
check "--no-self-update: v0.5 installed, launcher kept" 'has "Installed v0.5" && ! has "Updated run.sh" && cmp -s "$LAUNCHER" "$ROOT/run.sh"'
I2S_NO_SELF_UPDATE=1 run
check "I2S_NO_SELF_UPDATE=1: launcher kept" 'has "Up to date (v0.5)." && ! has "Updated run.sh" && cmp -s "$LAUNCHER" "$ROOT/run.sh"'
check "v0.5 keeps its verified run.sh with the release" cmp -s "$I2S_HOME/releases/v0.5/run.sh" "$W/srv/v0.5/run.sh"
run
check "self-update: launcher replaced by the one in v0.5" 'has "Updated run.sh to the launcher from v0.5" && cmp -s "$LAUNCHER" "$W/srv/v0.5/run.sh"'
check "self-update: new launcher started once and boots" 'has "launcher v0.5" && [ "$(grep -c '\''Updated run.sh'\'' <<<"$OUT")" -eq 1 ] && has "400" && has "System halted."'
check "self-update: old launcher saved as run.sh.previous" cmp -s "$I2S_HOME/run.sh.previous" "$ROOT/run.sh"
check "self-update: nothing left beside the launcher" [ "$(ls -A "$W/phone")" = run.sh ]
run
check "self-update: no second update when already current" '! has "Updated run.sh" && has "launcher v0.5"'
run --rollback
check "rollback does not downgrade the launcher" 'booted 0.1 && cmp -s "$LAUNCHER" "$W/srv/v0.5/run.sh"'
latest v0.6; run
check "tampered run.sh in a release: release refused" 'has "SHA-256 mismatch for run.sh" && [ ! -e "$I2S_HOME/releases/v0.6" ]'
check "tampered run.sh in a release: launcher unchanged" 'cmp -s "$LAUNCHER" "$W/srv/v0.5/run.sh" && ! has "tampered"'
latest v0.7-old; run
check "release without run.sh (old layout) installs and boots" 'has "Installed v0.7-old" && has "400" && ! has "Updated run.sh"'

# The v0.1-rc1 launcher, already on the Android phone, must still install a
# release whose SHA256SUMS also lists run.sh.
OLDHOME="$W/oldhome"; latest v0.5
OUT="$( (sleep 1.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 30 bash "$ROOT/tests/fixtures/run-v0.1-rc1.sh" 2>&1)"; RC=$?
printf '\n===== bash run-v0.1-rc1.sh (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.1-rc1 launcher installs a release that lists run.sh" 'has "Installed v0.5 (SHA-256 verified)." && has "400"'
stop_server

# ---- RISC-V K230 target (v0.2)
booted_rv() { has "[kernel] Intent to Silicon v$1, S-mode kernel on RISC-V K230" && has "= 400" && has "[kernel] system halt"; }
start_server
latest v0.8-rvcorrupt; run --target riscv64
check "RISC-V: release with a corrupt RISC-V image is refused" 'has "SHA-256 mismatch for system-riscv64.img" && [ ! -e "$I2S_HOME/releases/v0.8-rvcorrupt" ]'
stop_server
rm -rf "$I2S_HOME"; start_server; latest v0.2; run --target riscv64
check "RISC-V: first install of v0.2 boots the K230 image and computes 25 * 16 = 400" 'has "Installed v0.2" && booted_rv 0.2'
check "RISC-V: launcher names the K230 and the QEMU k230 machine" has "RISC-V K230  ("
check "RISC-V: v0.2 release carries a verified system-riscv64.img" '[ -f "$I2S_HOME/releases/v0.2/system-riscv64.img" ] && grep -q " system-riscv64.img$" "$I2S_HOME/releases/v0.2/SHA256SUMS"'
run
check "RISC-V: the chosen target is remembered for the next start" 'booted_rv 0.2 && [ "$(cat "$I2S_HOME/target")" = riscv64 ]'
run --offline --target arm64
check "--target arm64 switches back to the Raspberry Pi 3 image" 'booted 0.2 && ! has "RISC-V K230"'
run --offline --target k230
check "RISC-V: target alias k230 works offline" booted_rv 0.2
OUT="$(bash "$LAUNCHER" --list 2>&1)"
check "--list shows the targets of each release" has "v0.2  (arm64 riscv64 h616) (current)"
OUT="$(bash "$LAUNCHER" --offline --target sparc 2>&1)"; RC=$?
check "unknown target is refused with a message" 'has "unknown target: sparc" && [ "$RC" -ne 0 ]'
I2S_QEMU_RISCV="$W/bin/no-such-qemu" run --offline --target riscv64
check "RISC-V: missing qemu-system-riscv64 is reported" 'has "no-such-qemu not found" && [ "$RC" -ne 0 ]'
printf '#!/bin/sh\n[ "$1" = "--version" ] && echo "QEMU emulator version 8.2.2" && exit 0\necho "virt  RISC-V VirtIO board"\n' > "$W/bin/old-riscv"
chmod +x "$W/bin/old-riscv"
I2S_QEMU_RISCV="$W/bin/old-riscv" run --offline --target riscv64
check "RISC-V: a QEMU without the k230 machine is reported" 'has "does not list the k230 machine" && [ "$RC" -ne 0 ]'
latest v0.7-old; run --target riscv64
check "RISC-V: a release without a RISC-V image says so" 'has "Installed v0.7-old" && has "has no RISC-V image" && [ "$RC" -ne 0 ]'
run --use v0.2 --target riscv64
flip "$I2S_HOME/releases/v0.2/system-riscv64.img" 500
run --offline --target riscv64
check "RISC-V: tampered installed K230 image refused at launch" 'has "SHA-256 mismatch for system-riscv64.img" && ! has "S-mode kernel on RISC-V"'
# Interactive menu, in a real terminal (pty): answer 2, then calculate.
rm -rf "$I2S_HOME"; latest v0.2
OUT="$(python3 -I - "$LAUNCHER" <<'PY'
import os, pty, sys, time, select
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1]])
buf = b""
def until(s, t=30):
    global buf
    end = time.time() + t
    while s.encode() not in buf and time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 65536)
            except OSError: break
until("Choose 1, 2 or 3"); os.write(fd, b"2\r")
until("\x1b[J"); time.sleep(0.5); os.write(fd, b"25*16\r"); until("= 400", 10)
os.write(fd, b"q\r"); until("system halt", 10)
sys.stdout.write(buf.decode("utf-8", "replace"))
PY
)"
printf '\n===== interactive menu\n%s\n' "$OUT" >> "$LOG"
check "interactive menu: choosing 2 starts the K230 calculator" 'has "Which computer should QEMU start?" && booted_rv 0.2'
check "interactive menu: default offered is the Orange Pi Zero 2 on first use" has "Choose 1, 2 or 3 [3]:"

# ---- Orange Pi Zero 2 / H616 target (v0.3)
booted_h6() { has "BOOT0 (ARM64 assembly) from the H616 boot ROM" && has "Intent to Silicon v$1" && has "= 400" && has "System halted."; }
export I2S_QEMU_H616="$W/bin/qemu-h616"
rm -rf "$I2S_HOME"; latest v0.11-h6corrupt; run --target h616
check "H616: release with a corrupt SD card image is refused" 'has "SHA-256 mismatch for sdcard-h616.img" && [ ! -e "$I2S_HOME/releases/v0.11-h6corrupt" ]'
latest v0.2; run --target h616
check "H616: first install boots the Orange Pi Zero 2 image and computes 25 * 16 = 400" 'has "Installed v0.2" && booted_h6 0.2'
check "H616: launcher names the board and the orangepi-zero2 machine" has "Orange Pi Zero 2 (Allwinner H616)  ("
check "H616: release carries a verified sdcard-h616.img" '[ -f "$I2S_HOME/releases/v0.2/sdcard-h616.img" ] && grep -q " sdcard-h616.img$" "$I2S_HOME/releases/v0.2/SHA256SUMS"'
check "H616: QEMU ran a copy, the installed image is unchanged" '(cd "$I2S_HOME/releases/v0.2" && sha256sum -c --ignore-missing --quiet SHA256SUMS) && [ -f "$I2S_HOME/run/sdcard-h616.img" ]'
run
check "H616: the chosen target is remembered for the next start" 'booted_h6 0.2 && [ "$(cat "$I2S_HOME/target")" = h616 ]'
run --offline --target orangepi
check "H616: target alias orangepi works offline" booted_h6 0.2
run --offline --target riscv64
check "H616: --target riscv64 still starts the K230 from the same release" booted_rv 0.2
printf '#!/bin/sh\n[ "$1" = "--version" ] && echo "QEMU emulator version 11.1.4" && exit 0\necho "raspi3b  Raspberry Pi 3B (revision 1.2)"\n' > "$W/bin/stock-qemu"
chmod +x "$W/bin/stock-qemu"
I2S_QEMU_H616="$W/bin/stock-qemu" run --offline --target h616
check "H616: a QEMU without orangepi-zero2 is reported, pointing to this project's patch" 'has "no orangepi-zero2 machine" && [ "$RC" -ne 0 ]'
flip "$I2S_HOME/releases/v0.2/sdcard-h616.img" 9000
run --offline --target h616
check "H616: tampered installed SD card image refused at launch" 'has "SHA-256 mismatch for sdcard-h616.img" && ! has "H616 boot ROM"'
latest v0.7-old; run --target h616
check "H616: a release without the Orange Pi image says so" 'has "has no Orange Pi Zero 2 image" && [ "$RC" -ne 0 ]'
unset I2S_QEMU_H616
# The QEMU shipped in the release: fetched only where it can run (Termux on ARM64;
# I2S_FETCH_QEMU=1 here), checked like every other file, then used.
rm -rf "$I2S_HOME"; latest v0.9-qemu; run --target h616 --update-only
check "H616: off Termux the release's Termux QEMU is not downloaded" 'has "Installed v0.9-qemu" && [ ! -e "$I2S_HOME/releases/v0.9-qemu/qemu-system-aarch64-i2s" ]'
I2S_FETCH_QEMU=1 run --target h616
check "H616: with the QEMU wanted, an install missing it is completed" 'has "incomplete or damaged; installing it again" && [ -x "$I2S_HOME/releases/v0.9-qemu/qemu-system-aarch64-i2s" ]'
check "H616: the release's own QEMU starts the Orange Pi image" 'has "[bundled orangepi QEMU]" && booted_h6 0.2'
latest v0.10-qemubad; I2S_FETCH_QEMU=1 run --target h616
check "H616: a release whose QEMU file was changed is refused" 'has "SHA-256 mismatch for qemu-system-aarch64-i2s" && [ ! -e "$I2S_HOME/releases/v0.10-qemubad" ] && has "[bundled orangepi QEMU]"'

# The language model (v0.5): image installed with the release, model file fetched on first use
run_llm() {   # args... ; drives the story prompt: greedy, 24 tokens, one story, /quit
  OUT="$( (sleep "${LLM_WAIT:-4}"; printf '/temp 0\n'; sleep 0.3; printf '/tokens 24\n'; sleep 0.3; printf 'Once upon a time\n'; sleep 3; printf '/quit\n'; sleep 1) \
        | timeout 60 bash "$LAUNCHER" "$@" 2>&1)"
  RC=$?
  printf '\n===== bash run.sh %s (exit %s)\n%s\n' "$*" "$RC" "$OUT" >> "$LOG"
}
told() { has "Intent to Silicon v$1" && has "'llm-stories' at EL0" && has "[llm] 24 tokens" && has "exited with status 0" && has "System halted."; }
rm -rf "$I2S_HOME"; latest v0.2; run; latest v0.12-llm; run
check "LLM: install brings a verified llm-pi3.img, the model file is not downloaded yet" 'has "Installed v0.12-llm" && grep -q " llm-pi3.img$" "$I2S_HOME/releases/v0.12-llm/SHA256SUMS" && [ -f "$I2S_HOME/releases/v0.12-llm/llm-pi3.img" ] && [ ! -e "$I2S_HOME/models" ] && booted 0.2'
LLM_WAIT=6 run_llm --target llm
check "LLM: first start downloads and verifies the model file, then a story is written" 'has "Downloading the language model file stories15M.i2sm" && has "Model file verified (SHA-256)" && told 0.2'
check "LLM: launcher names the image, the C engine, the model file and raspi3b" 'has "language model, engine in C  (" && has "byte model file, QEMU machine raspi3b"'
check "LLM: the kernel checked the model file and mapped it read-only" has "'delivery-test', 1063000 bytes at 0x08000000, checksum"
check "LLM: the model file is kept under its checksum in models/" '[ "$(ls "$I2S_HOME/models" | grep -c "^stories15M-[0-9a-f]\{16\}\.i2sm$")" = 1 ]'
run_llm --offline --target model
check "LLM: offline start with the stored model, no download (alias model)" '! has "Downloading" && told 0.2'
check "LLM: the chosen target is remembered" '[ "$(cat "$I2S_HOME/target")" = llm ]'
flip "$(ls "$I2S_HOME"/models/*.i2sm)" 3000
LLM_WAIT=6 run_llm --target llm
check "LLM: a damaged stored model file is fetched again" 'has "stored model file failed its SHA-256 check" && has "Model file verified" && told 0.2'
rm -rf "$I2S_HOME/models"; run_llm --offline --target llm
check "LLM: offline with no model file says how to get it" 'has "not downloaded yet. Run bash run.sh online once" && [ "$RC" -ne 0 ]'
latest v0.13-llmbad; run_llm --target llm
check "LLM: a model file changed on the server is refused and not kept" 'has "stories15M.i2sm failed verification" && [ -z "$(ls -A "$I2S_HOME/models" 2>/dev/null)" ] && [ "$RC" -ne 0 ]'
LLM_WAIT=6 run_llm --use v0.12-llm --target llm
check "LLM: --use goes back to a release and fetches its model file" 'has "Using v0.12-llm" && told 0.2'
latest v0.14-llm; LLM_WAIT=6 run_llm --target llm
check "LLM: a newer release with the same model file does not download it again" 'has "Installed v0.14-llm" && ! has "Downloading the language model" && told 0.2'
run_llm --offline --target llm --use v0.2
check "LLM: a release without the model image says so" 'has "has no language model image" && [ "$RC" -ne 0 ]'
run --offline --target pi3 --use v0.14-llm
check "LLM: the v0.1 calculator still starts from the same release" booted 0.2

# The assembly engine (v0.6): a second image on the same kernel, with the same model file
told_asm() { has "Intent to Silicon v$1" && has "'llm-stories-asm' at EL0" && has "Engine: hand-written ARM64 assembly" \
             && has "[llm] 24 tokens" && has "exited with status 0" && has "System halted."; }
story() { printf '%s\n' "$OUT" | tr -d '\r' | awk '/^\[llm\] 24 tokens/ { exit } p { print } /^story> Once upon a time$/ { p = 1 }'; }
latest v0.15-asm; LLM_WAIT=6 run_llm --target asm
check "ASM: update brings a verified llm-asm-pi3.img and the assembly engine writes a story" 'has "Installed v0.15-asm" && grep -q " llm-asm-pi3.img$" "$I2S_HOME/releases/v0.15-asm/SHA256SUMS" && told_asm 0.2'
check "ASM: launcher names the assembly engine, its image and the model file" 'has "language model, engine in hand-written assembly  (" && has "byte model file, QEMU machine raspi3b"'
check "ASM: the model file the C engine uses is reused, not downloaded again" '! has "Downloading the language model"'
S_ASM="$(story)"
run_llm --offline --target llm
S_C="$(story)"
printf '\n===== stories: C engine\n%s\n===== assembly engine\n%s\n' "$S_C" "$S_ASM" >> "$LOG"
check "ASM: the C engine in the same release still writes its story" told 0.2
check "ASM: both engines write the same story (temperature 0, 24 tokens)" '[ -n "$S_C" ] && [ "$S_C" = "$S_ASM" ]'
run_llm --offline --target 5
check "ASM: target alias 5 works offline and is remembered" 'told_asm 0.2 && [ "$(cat "$I2S_HOME/target")" = llm-asm ]'
run_llm --offline --target asm --use v0.14-llm
check "ASM: a release without the assembly image says so" 'has "has no assembly language model image" && [ "$RC" -ne 0 ]'
# the five-way menu in a real terminal: Enter takes the default, the assembly engine on first use
rm -rf "$I2S_HOME"; latest v0.15-asm
OUT="$(python3 -I - "$LAUNCHER" <<'PY'
import os, pty, sys, time, select
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1]])
buf = b""
def until(s, t=60):
    global buf
    end = time.time() + t
    while s.encode() not in buf and time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 65536)
            except OSError: break
until("Choose 1, 2, 3, 4 or 5"); os.write(fd, b"\r")
until("story> "); os.write(fd, b"/quit\r"); until("System halted.", 20)
sys.stdout.write(buf.decode("utf-8", "replace"))
PY
)"
printf '\n===== interactive menu, v0.6 layout\n%s\n' "$OUT" >> "$LOG"
check "ASM: interactive menu offers five targets, the assembly engine by default on first use" 'has "Choose 1, 2, 3, 4 or 5 [5]:" && has "5) ARM64   Raspberry Pi 3B        (story writer, engine in hand-written assembly, v0.6)"'
check "ASM: Enter starts the assembly engine, /quit halts" 'has "'"'"'llm-stories-asm'"'"' at EL0" && has "Goodbye." && has "System halted."'

# The K230 chat (v0.7): chat-k230.img and chat-models.txt come with the release; a model
# file is downloaded from "Hugging Face" (the test server) when it is first chosen.
run_chat() {   # args... ; plain mode, one question, /quit
  OUT="$( (sleep "${CHAT_WAIT:-4}"; printf '/plain on\n'; sleep 0.5; printf '/long 5\n'; sleep 0.5; printf 'Hello there\n'; sleep 3; printf '/quit\n'; sleep 1) \
          | timeout 60 bash "$LAUNCHER" "$@" 2>&1)"; RC=$?
  printf '\n===== bash run.sh %s (exit %s)\n%s\n' "$*" "$RC" "$OUT" >> "$LOG"
}
chatted() { has "[kernel] starting 'chat' in U-mode" && has "[plain mode]" && has "reply 5 tokens in" && has "[chat] stopping the K230" && has "'chat' exited with status 0"; }
rm -rf "$I2S_HOME"; latest v0.16-chat; CHAT_WAIT=6 run_chat --target chat --model tiny
check "CHAT: install brings verified chat-k230.img and chat-models.txt" 'has "Installed v0.16-chat" && grep -q " chat-k230.img$" "$I2S_HOME/releases/v0.16-chat/SHA256SUMS" && grep -q " chat-models.txt$" "$I2S_HOME/releases/v0.16-chat/SHA256SUMS"'
check "CHAT: the chosen model is downloaded once and its SHA-256 checked" 'has "Downloading Tiny test" && has "Checksum OK (SHA-256" && [ -f "$I2S_HOME/models/tiny.gguf" ] && [ -f "$I2S_HOME/models/tiny.gguf.ok" ]'
check "CHAT: the launcher names the program, the model size and the k230 machine" 'has "Starting the K230 chat:" && has "byte program + 16 MB model," && has "QEMU machine k230. /quit stops it (or Ctrl-A then X)."'
check "CHAT: the chat starts with the model, answers and /quit stops the K230" chatted
check "CHAT: the kernel checked and mapped the model file read-only" 'has "model file: GGUF version 3" && has "model mapped R-- at 0xC0001000"'
run_chat --offline --target chat
check "CHAT: offline, the stored model is used without a download, and the choice is remembered" '! has "Downloading" && chatted && [ "$(cat "$I2S_HOME/target")" = chat ] && [ "$(cat "$I2S_HOME/chat-model")" = tiny ]'
run_chat --offline --target chat --model tiny3
check "CHAT: offline, a model not downloaded yet is reported" 'has "Tiny Qwen3 test is not downloaded yet" && [ "$RC" -ne 0 ]'
run_chat --target qwen --model tiny3
check "CHAT: a second model is downloaded and used (alias qwen)" 'has "Downloading Tiny Qwen3 test" && chatted'
run_chat --target chat --model bad
check "CHAT: a model file whose SHA-256 does not match is refused and not kept" 'has "Changed file failed verification" && ! has "Starting the K230 chat" && [ ! -e "$I2S_HOME/models/bad.gguf" ] && [ ! -e "$I2S_HOME/models/bad.gguf.part" ]'
flip "$I2S_HOME/models/tiny.gguf" 9000; touch -d "2020-01-01" "$I2S_HOME/models/tiny.gguf"
run_chat --target chat --model tiny
check "CHAT: a stored model changed on disk is noticed and fetched again" 'has "Downloading Tiny test" && chatted'
run_chat --offline --target chat --model "$W/tm/tiny-qwen3.gguf"
check "CHAT: a GGUF file of your own is checked, saved in the list and used" 'has "GGUF file, 16 MB: OK" && has "fits in the K230 model memory (1 GB): OK" && has "Saved as model 5 in the list" && chatted && grep -qxF "$W/tm/tiny-qwen3.gguf" "$I2S_HOME/models/own.list"'
run_chat --offline --target chat --model "$W/tm/not-gguf.bin"
check "CHAT: a file that is not GGUF is refused before QEMU starts" 'has "is not a GGUF file" && ! has "Starting the K230 chat" && [ "$RC" -ne 0 ]'
run_chat --offline --target chat --model "$W/tm/too-big.gguf"
check "CHAT: a file bigger than the 1 GB model memory is refused" 'has "the K230 chat has 1 GB of memory for the model" && ! has "Starting the K230 chat" && [ "$RC" -ne 0 ]'
latest v0.15-asm; I2S_HOME="$W/home-nochat" run_chat --target chat; latest v0.16-chat
check "CHAT: a release without the chat says so" 'has "has no K230 chat (it arrived in v0.7)" && [ "$RC" -ne 0 ]'
run --offline --target riscv64 --use v0.16-chat
check "CHAT: the K230 calculator still starts from the chat release" booted_rv 0.2
run --offline --target pi3
check "CHAT: the Pi 3 calculator still starts from the chat release" booted 0.2
LLM_WAIT=6 run_llm --target asm
check "CHAT: the assembly story engine still starts from the chat release" told_asm 0.2
# the six-way menu and the model menu, in a real terminal
rm -f "$I2S_HOME/target" "$I2S_HOME/chat-model"
OUT="$(python3 -I - "$LAUNCHER" <<'PY'
import os, pty, sys, time, select
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1], "--offline"])
buf = b""
def until(s, t=60):
    global buf
    end = time.time() + t
    while s.encode() not in buf and time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 65536)
            except OSError: break
until("Choose 1, 2, 3, 4, 5 or 6"); os.write(fd, b"\r")
until("Chat on the K230: which model?"); until("]: "); os.write(fd, b"1\r")
until("[chat] ready"); time.sleep(0.5); os.write(fd, b"/quit\r"); until("system halt", 20)
sys.stdout.write(buf.decode("utf-8", "replace"))
PY
)"
printf '\n===== interactive menu, v0.7 layout\n%s\n' "$OUT" >> "$LOG"
check "CHAT: the menu offers six targets, the chat by default on first use" 'has "Choose 1, 2, 3, 4, 5 or 6 [6]:" && has "6) RISC-V  Kendryte K230     (chat with a"'
check "CHAT: the model menu lists the models with their state and your own files" 'has "1) Tiny test" && has "downloaded, checksum OK" && has "2) Tiny Qwen3 test" && has "4) A GGUF file of my own" && has "5) tiny-qwen3.gguf"'
check "CHAT: picking 1 starts the chat screen; /quit halts" 'has "INTENT TO SILICON  CHAT   K230 v0.7" && has "Tiny test  Q8_0  16 MB" && has "system halt"'
# The released v0.6 launcher (on the phone now) updating to a v0.7-layout release
OLDHOME="$W/oldhome6"; latest v0.16-chat
mkdir -p "$W/phone6"; cp "$ROOT/tests/fixtures/run-v0.6.sh" "$W/phone6/run.sh"
OUT="$( (sleep 2.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 60 bash "$W/phone6/run.sh" --target arm64 2>&1)"; RC=$?
printf '\n===== bash run-v0.6.sh --target arm64 (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.6 launcher: updates itself, then the new launcher adds the chat image and model list" 'has "Updated run.sh to the launcher from v0.16-chat" && has "incomplete or damaged; installing it again" && [ -f "$OLDHOME/releases/v0.16-chat/chat-k230.img" ] && [ -f "$OLDHOME/releases/v0.16-chat/chat-models.txt" ] && booted 0.2'

# The released v0.5 launcher (on the phone now) updating to a v0.6-layout release:
# it fetches the files it knows, replaces itself, and the new run.sh adds llm-asm-pi3.img.
OLDHOME="$W/oldhome5"; latest v0.15-asm
mkdir -p "$W/phone5"; cp "$ROOT/tests/fixtures/run-v0.5.sh" "$W/phone5/run.sh"
OUT="$( (sleep 2.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 60 bash "$W/phone5/run.sh" --target arm64 2>&1)"; RC=$?
printf '\n===== bash run-v0.5.sh --target arm64 (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.5 launcher: updates itself, then the new launcher adds the assembly engine image" 'has "Updated run.sh to the launcher from v0.15-asm" && has "incomplete or damaged; installing it again" && [ -f "$OLDHOME/releases/v0.15-asm/llm-asm-pi3.img" ] && booted 0.2'

# The released v0.4 launcher (on the phone now) updating to a v0.5-layout release:
# it fetches the files it knows, replaces itself, and the new run.sh adds llm-pi3.img.
OLDHOME="$W/oldhome4"; latest v0.14-llm
mkdir -p "$W/phone4"; cp "$ROOT/tests/fixtures/run-v0.4.sh" "$W/phone4/run.sh"
OUT="$( (sleep 2.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 60 bash "$W/phone4/run.sh" --target arm64 2>&1)"; RC=$?
printf '\n===== bash run-v0.4.sh --target arm64 (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.4 launcher: updates itself, then the new launcher adds the language model image" 'has "Updated run.sh to the launcher from v0.14-llm" && has "incomplete or damaged; installing it again" && [ -f "$OLDHOME/releases/v0.14-llm/llm-pi3.img" ] && booted 0.2'

# The released v0.2 launcher (on the phone now) updating to a v0.3-layout release:
# it fetches the files it knows, replaces itself with the new run.sh, and the new
# run.sh completes the install with the Orange Pi image. (It cannot be given
# --target h616, which v0.2 does not know, so it boots the remembered ARM64 target.)
OLDHOME="$W/oldhome3"; latest v0.5
mkdir -p "$W/phone3"; cp "$ROOT/tests/fixtures/run-v0.2.sh" "$W/phone3/run.sh"
OUT="$( (sleep 2.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 60 bash "$W/phone3/run.sh" 2>&1)"; RC=$?
printf '\n===== bash run-v0.2.sh (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.2 launcher: updates itself, then the new launcher adds the Orange Pi image" 'has "Updated run.sh to the launcher from v0.5" && has "incomplete or damaged; installing it again" && [ -f "$OLDHOME/releases/v0.5/sdcard-h616.img" ] && booted 0.2'

# The released v0.1 launcher (on the phone now) updating to a v0.2-layout release:
# it fetches only the files it knows, replaces itself with the new run.sh, and the
# new run.sh completes the install with the RISC-V image.
OLDHOME="$W/oldhome2"; latest v0.5
mkdir -p "$W/phone2"; cp "$ROOT/tests/fixtures/run-v0.1.sh" "$W/phone2/run.sh"
OUT="$( (sleep 2.5; printf '25 * 16\n'; sleep 0.5; printf 'exit\n'; sleep 1) | I2S_HOME="$OLDHOME" timeout 60 bash "$W/phone2/run.sh" 2>&1)"; RC=$?
printf '\n===== bash run-v0.1.sh (exit %s)\n%s\n' "$RC" "$OUT" >> "$LOG"
check "v0.1 launcher: updates itself, then the new launcher adds the RISC-V image" 'has "Updated run.sh to the launcher from v0.5" && has "incomplete or damaged; installing it again" && [ -f "$OLDHOME/releases/v0.5/system-riscv64.img" ] && has "400"'
stop_server

rm -rf "$I2S_HOME"; run
check "first install while offline fails cleanly with a message" 'has "cannot reach GitHub and nothing is installed yet" && [ "$RC" -ne 0 ]'

echo "$pass of $((pass+fail)) delivery checks passed (log: $LOG)"
if [ "$fail" -ne 0 ] && [ -n "${GITHUB_ACTIONS:-}" ]; then
  # make the log readable from the run's annotations
  echo "::error title=delivery log tail::$(tail -n 60 "$LOG" | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')"
fi
[ "$fail" -eq 0 ]
