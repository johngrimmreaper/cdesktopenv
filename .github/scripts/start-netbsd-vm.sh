#!/usr/bin/env bash
# Boot NetBSD's preinstalled amd64 disk, using its own CD boot blocks for a serial console.
set -euo pipefail
series=${1:?expected NetBSD series}
scripts=$(cd "$(dirname "$0")" && pwd)
job=$RUNNER_TEMP/netbsd-ci
logs=$job/diagnostics
vm=$job/vm
umask 077
mkdir -p "$vm/seed" "$logs"
cd "$vm"
bash "$scripts/fetch-netbsd-image.sh" "$series" "$logs"
version=$(cat version)
echo "release=$version" >> "$GITHUB_OUTPUT"
cat "$logs/image.txt" | tee -a "$GITHUB_STEP_SUMMARY"

gzip -dc live.img.gz | dd of=guest.raw bs=1M conv=sparse status=none
rm live.img.gz
# The official images use either a BSD disklabel or a labeled GPT FFS root.
sfdisk --json guest.raw > "$logs/disk-layout.json"
case $(jq -er '.partitiontable.label' "$logs/disk-layout.json") in
    dos) boot_device=hd0a ;;
    gpt)
        label=$(jq -er '[.partitiontable.partitions[] |
            select((.type | ascii_downcase) == "49f48d5a-b10e-11dc-b99b-0019d1879648") |
            .name] | select(length == 1) | .[0]' "$logs/disk-layout.json")
        [[ $label =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Invalid GPT root label" >&2; exit 1; }
        boot_device="NAME=$label"
        ;;
    *) echo "Unsupported NetBSD live image partition table" >&2; exit 1 ;;
esac
truncate -s 24G guest.raw
tar -xf base.set -C seed --strip-components=3 ./usr/mdec/boot ./usr/mdec/bootxx_cd9660
rm base.set
ssh-keygen -q -t ed25519 -N '' -f client
cp client.pub seed/client.pub
cat > seed/boot.cfg <<BOOT
consdev=com0,115200
timeout=0
menu=Boot the live disk:boot ${boot_device}:netbsd
BOOT
cat > seed/init.sh <<'INIT'
set -eu
umask 077
mkdir -p /root/.ssh /etc/rc.conf.d
install -m 600 /mnt/client.pub /root/.ssh/authorized_keys
echo 'sshd_flags="-o PermitRootLogin=prohibit-password -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no"' > /etc/rc.conf.d/sshd
/etc/rc.d/sshd restart
printf 'CDE_HOST_KEY '
cat /etc/ssh/ssh_host_ed25519_key.pub
INIT
xorriso -as mkisofs -quiet -R -l -iso-level 2 -b bootxx_cd9660 \
    -no-emul-boot -boot-load-size 4 -o seed.iso seed

accel=(-accel tcg,thread=multi -cpu max)
if [[ -c /dev/kvm && ! -w /dev/kvm ]]; then
    sudo -n setfacl -m "u:$(id -un):rw" /dev/kvm || echo "KVM access unavailable"
fi
if [[ -r /dev/kvm && -w /dev/kvm ]]; then accel=(-accel kvm -cpu host); fi
qemu-system-x86_64 --version > "$logs/qemu.txt"
printf 'Acceleration: %s\n' "${accel[*]}" >> "$logs/qemu.txt"
# An ephemeral loopback port also allows independent local validation jobs.
qemu-system-x86_64 "${accel[@]}" -smp "$(( $(nproc) < 4 ? $(nproc) : 4 ))" -m 5G \
    -display none -boot order=d -drive file=guest.raw,format=raw,if=virtio -cdrom seed.iso \
    -netdev user,id=net0,hostfwd=tcp:127.0.0.1:0-:22 -device e1000,netdev=net0 \
    -chardev "socket,id=console,path=$vm/serial.sock,server=on,wait=off,logfile=$logs/serial.log" \
    -serial chardev:console -monitor "unix:$vm/monitor.sock,server=on,wait=off" \
    -pidfile "$vm/qemu.pid" -daemonize

python3 - "$vm" "$logs/serial.log" <<'PY'
import pathlib
import re
import socket
import sys
import time

vm = pathlib.Path(sys.argv[1])
log = pathlib.Path(sys.argv[2])
deadline = time.monotonic() + 1200

# Drain the serial socket as QEMU writes to it. Leaving a connected reader
# idle can block the bootloader while it prints its progress characters.
with socket.socket(socket.AF_UNIX) as serial:
    serial.connect(str(vm / "serial.sock"))
    pending = log.read_bytes()
    def expect(pattern):
        global pending
        while True:
            match = re.search(pattern, pending)
            if match:
                pending = pending[match.end():]
                return match
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                sys.exit(f"Timed out waiting for {pattern!r}. See serial.log")
            serial.settimeout(remaining)
            block = serial.recv(16384)
            if not block:
                sys.exit("QEMU serial console closed")
            pending = (pending + block)[-65536:]

    expect(rb"login: ")
    serial.sendall(b"root\r")
    expect(rb"(?m)^.{0,100}# ")
    serial.sendall(b"mount -r -t cd9660 /dev/cd0a /mnt && sh /mnt/init.sh && umount /mnt\r")
    key = expect(rb"(?m)^CDE_HOST_KEY (ssh-ed25519 [A-Za-z0-9+/=]+) ").group(1).decode()

with socket.socket(socket.AF_UNIX) as monitor:
    monitor.settimeout(10)
    monitor.connect(str(vm / "monitor.sock"))
    def prompt():
        data = b""
        while b"(qemu)" not in data:
            block = monitor.recv(8192)
            if not block:
                sys.exit("QEMU monitor closed")
            data += block
        return data
    prompt()
    monitor.sendall(b"info usernet\n")
    response = prompt()
    match = re.search(rb"TCP\[HOST_FORWARD\]\s+\d+\s+127\.0\.0\.1\s+(\d+)\s+\S+\s+22\b", response)
    if not match:
        sys.exit(f"SSH port forward absent from QEMU: {response!r}")
    port = match.group(1).decode()
(vm / "port").write_text(port + "\n")
(vm / "known_hosts").write_text(f"[127.0.0.1]:{port} {key}\n")
PY

cat > "$job/ssh_config" <<SSH
Host netbsd
    HostName 127.0.0.1
    Port $(cat port)
    User root
    IdentityFile $vm/client
    IdentitiesOnly yes
    BatchMode yes
    StrictHostKeyChecking yes
    UserKnownHostsFile $vm/known_hosts
    GlobalKnownHostsFile /dev/null
    ConnectTimeout 8
    ServerAliveInterval 30
    ServerAliveCountMax 5
SSH
for attempt in {1..30}; do
    if ssh -F "$job/ssh_config" netbsd true 2>>"$logs/ssh.log"; then break; fi
    sleep 2
done
ssh -F "$job/ssh_config" netbsd sh -s -- "$version" <<'GUEST' | tee "$logs/guest-os.txt"
set -eu
export PATH=/sbin:/usr/sbin:/bin:/usr/bin
uname -a
head -1 /etc/release
test "$(uname -s)" = NetBSD
test "$(uname -m)" = amd64
test "$(uname -p)" = x86_64
test "$(uname -r)" = "$1"
awk -v expected="$1/amd64" '$1=="NetBSD" && $2==expected {found=1} END {exit !found}' /etc/release
sysctl hw.ncpu hw.physmem64
df -h /
GUEST
cat "$logs/guest-os.txt" >> "$GITHUB_STEP_SUMMARY"
