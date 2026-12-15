#!/data/data/com.termux/files/usr/bin/bash
# Runs inside termux/termux-docker. $1 = mounted repository.
set -eux
W=$1
export DEBIAN_FRONTEND=noninteractive
yes | pkg update -y >/dev/null 2>&1 || apt-get update
apt-get install -y qemu-system-aarch64-headless >/dev/null
uname -a
Q=$HOME/qemu-system-aarch64-i2s
cp "$W/out/qemu-system-aarch64-i2s" "$Q"; chmod +x "$Q"
"$Q" --version
"$Q" -machine help | tee "$HOME/machines.txt"
if grep -q orangepi-zero2 "$HOME/machines.txt"; then echo "orangepi-zero2 present"; fi
if [ -x "$W/qemu/termux/boot_test.sh" ]; then bash "$W/qemu/termux/boot_test.sh" "$W" "$Q"; fi
