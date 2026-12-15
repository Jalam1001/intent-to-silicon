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
cp "$W/build/h616/out/sectest-h616.img" "$HOME/sectest.img"
sec="$(timeout 60 "$Q" -M orangepi-zero2 -display none -serial stdio -monitor none -no-reboot \
  -drive "file=$HOME/sectest.img,if=sd,format=raw" < /dev/null 2>&1 | tr -d '\r' || true)"
if grep -q "\[sectest\] RESULT: PASS" <<<"$sec"; then
  echo "[PASS] termux sectest: $(grep -F '[sectest] RESULT' <<<"$sec")"
else
  echo "[FAIL] termux sectest"; printf '%s\n' "$sec" | tail -n 20; fail=1
fi
exit $fail
