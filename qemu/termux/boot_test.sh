#!/data/data/com.termux/files/usr/bin/bash
# Runs inside termux/termux-docker after container_test.sh. $1 = mounted
# repository, with rel/ = the release files built by scripts/make_release.sh
# (QEMU_TERMUX set); $2 = the Termux QEMU binary.
# Installs rel/ the way run.sh lays out a release, starts it with run.sh itself
# (--offline --target h616, so run.sh picks the release's own QEMU), computes,
# quits, and checks the output; then runs the security test image.
set -euo pipefail
W=$1 Q=$2
V="v$(tr -d ' \n' < "$W/VERSION")"
H="$HOME/i2s-home"
rm -rf "$H"; mkdir -p "$H/releases"
cp -r "$W/rel" "$H/releases/$V"
ln -s "releases/$V" "$H/current"
out="$( (sleep 5; printf '2+2\r'; sleep 1; printf 'sqrt(2)\r'; sleep 1; printf 'pi*2\r'; sleep 1; printf 'q\r'; sleep 3) \
  | I2S_HOME="$H" timeout 90 bash "$W/rel/run.sh" --offline --target h616 2>&1 | tr -d '\r' | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' || true)"
printf '%s\n' "$out" | grep -v '^\s*$' | tail -n 40
fail=0
for want in "QEMU: the Orange Pi build that came with $V" "BOOT0 (ARM64 assembly) from the H616 boot ROM" \
            "Intent to Silicon $V" "= 4" "= 1.41421356237" "= 6.28318530718" "Calculator closed." \
            "integrity check passed" "System halted."; do
  if grep -qF -- "$want" <<<"$out"; then echo "[PASS] termux run.sh: $want"; else echo "[FAIL] termux run.sh: $want"; fail=1; fi
done
# v0.5 language model, started by run.sh with Termux's own qemu-system-aarch64 (as on the phone);
# the model file is placed where run.sh keeps it after its first download
if [ -f "$W/rel/llm-pi3.img" ]; then
  sha="$(awk '$2 == "stories15M.i2sm" {print $1}' "$W/rel/SHA256SUMS")"
  mkdir -p "$H/models"; cp "$W/rel/stories15M.i2sm" "$H/models/stories15M-${sha:0:16}.i2sm"
  rm -f "$H/releases/$V/stories15M.i2sm"
  out="$( (sleep 20; printf '/temp 0\r'; sleep 2; printf '/tokens 20\r'; sleep 2; printf 'Once upon a time\r'; sleep 20; printf '/quit\r'; sleep 5) \
    | I2S_HOME="$H" timeout 180 bash "$W/rel/run.sh" --offline --target llm 2>&1 | tr -d '\r' || true)"
  printf '%s\n' "$out" | grep -v '^\s*$' | tail -n 25
  for want in "language model, engine in C  (" "Model file checked" "'llm-stories' at EL0" "[llm] 20 tokens" \
              "exited with status 0" "integrity check passed" "System halted."; do
    if grep -qF -- "$want" <<<"$out"; then echo "[PASS] termux run.sh llm: $want"; else echo "[FAIL] termux run.sh llm: $want"; fail=1; fi
  done
  story() { awk '/^\[llm\] 20 tokens/ { exit } p { print } /^story> Once upon a time$/ { p = 1 }' <<<"$1"; }
  s_c="$(story "$out")"
  # v0.6: the same app written in assembly, same model file
  if [ -f "$W/rel/llm-asm-pi3.img" ]; then
    out="$( (sleep 20; printf '/temp 0\r'; sleep 2; printf '/tokens 20\r'; sleep 2; printf 'Once upon a time\r'; sleep 20; printf '/quit\r'; sleep 5) \
      | I2S_HOME="$H" timeout 180 bash "$W/rel/run.sh" --offline --target asm 2>&1 | tr -d '\r' || true)"
    printf '%s\n' "$out" | grep -v '^\s*$' | tail -n 25
    for want in "language model, engine in hand-written assembly  (" "Model file checked" "'llm-stories-asm' at EL0" \
                "Engine: hand-written ARM64 assembly" "[llm] 20 tokens" "exited with status 0" "integrity check passed" "System halted."; do
      if grep -qF -- "$want" <<<"$out"; then echo "[PASS] termux run.sh asm: $want"; else echo "[FAIL] termux run.sh asm: $want"; fail=1; fi
    done
    s_a="$(story "$out")"
    if [ -n "$s_c" ] && [ "$s_c" = "$s_a" ]; then echo "[PASS] termux: both engines wrote the same story"; else
      echo "[FAIL] termux: stories differ"; printf 'C:\n%s\nassembly:\n%s\n' "$s_c" "$s_a"; fail=1; fi
  fi
fi
# v0.7 K230 chat, started by run.sh with Termux's own qemu-system-riscv64 (as on the phone),
# with a stand-in model given as a GGUF file of one's own
if [ -f "$W/rel/chat-k230.img" ] && [ -f "$W/tm/tiny.gguf" ]; then
  out="$( (sleep 8; printf '/plain on\r'; sleep 1; printf '/long 5\r'; sleep 1; printf 'Hello there\r'; sleep 8; printf '/quit\r'; sleep 3) \
    | I2S_HOME="$H" timeout 150 bash "$W/rel/run.sh" --offline --target chat --model "$W/tm/tiny.gguf" 2>&1 | tr -d '\r' || true)"
  printf '%s\n' "$out" | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' | grep -v '^\s*$' | tail -n 25
  for want in "fits in the K230 model memory (1 GB): OK" "Starting the K230 chat:" "model file: GGUF version 3" \
              "model mapped R-- at 0xC0001000" "[plain mode]" "reply 5 tokens in" "[chat] stopping the K230" \
              "'chat' exited with status 0" "system halt"; do
    if grep -qF -- "$want" <<<"$out"; then echo "[PASS] termux run.sh chat: $want"; else echo "[FAIL] termux run.sh chat: $want"; fail=1; fi
  done
fi
cp "$W/build/h616/out/sectest-h616.img" "$HOME/sectest.img"
sec="$(timeout 60 "$Q" -M orangepi-zero2 -display none -serial stdio -monitor none -no-reboot \
  -drive "file=$HOME/sectest.img,if=sd,format=raw" < /dev/null 2>&1 | tr -d '\r' || true)"
if grep -q "\[sectest\] RESULT: PASS" <<<"$sec"; then
  echo "[PASS] termux sectest: $(grep -F '[sectest] RESULT' <<<"$sec")"
else
  echo "[FAIL] termux sectest"; printf '%s\n' "$sec" | tail -n 20; fail=1
fi
exit $fail
