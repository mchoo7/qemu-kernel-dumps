# QEMU kernel-dump testing

This guide boots one FreeBSD guest per architecture, forces a kernel panic,
writes a minidump to a reusable raw dump device, and copies the kernel, debug
file, dump, and `core.txt` to a shared FAT32 image. A panic dump cannot be
written directly to FAT: filesystems are unavailable while the kernel dumps.
After reboot, `savecore` copies it to the guest filesystem.

The six architecture names are `amd64`, `armv7`, `aarch64`, `powerpc64`,
`powerpc64le`, and `riscv64`. Use 1 GiB of guest RAM to keep dumps below
FAT32's 4 GiB per-file limit.

## Build root images

Use `build-vm-images.sh` to build all six bootable raw images with their
generic kernels. `SRCROOT` points to the FreeBSD source tree. The script writes
images under `VMROOT/root`. Set `VMROOT`, `SRCROOT`, `JOBS`, `VMSIZE`, and
`ARCHES` in the environment or pass them as named `KEY=value` arguments after
the script name. Arguments take precedence over environment variables. The
defaults are `/home/mchoo/cfi-vms` for `VMROOT` and `/home/mchoo/freebsd/src`
for `SRCROOT`.

```sh
export SRCROOT=/usr/home/mchoo/freebsd/src
export VMROOT=/usr/home/mchoo/vm-images
./build-vm-images.sh
```

```sh
./build-vm-images.sh VMROOT=/usr/home/mchoo/vm-images SRCROOT=/usr/home/mchoo/freebsd/src
```

`ARCHES` takes a space-separated list of `arch/kernconf` entries using
FreeBSD's `TARGET_ARCH` names. The default list specifies
`powerpc64/GENERIC64`, `powerpc64le/GENERIC64LE`, and `GENERIC` for the other
four architectures. Explicit configurations must exist under
`$SRCROOT/sys/$TARGET/conf`. The script checks every entry before building
any images. For a bare architecture or an entry ending in `/`, FreeBSD
chooses the kernel configuration.

```sh
./build-vm-images.sh JOBS=4 VMSIZE=16g ARCHES='amd64/GENERIC-NODEBUG aarch64 riscv64/'
```

The script writes one `<arch>.raw` image per architecture. The kernel and
matching debug file in each image come from the same build. `JOBS` defaults
to the host CPU count and `VMSIZE` defaults to `8g`.

## Create images

Create one root disk per architecture, one reusable raw dump disk, and one
shared FAT32 collector image:

```sh
VMROOT=/usr/home/mchoo/vm-images
mkdir -p "$VMROOT/extracted"
truncate -s 2G  "$VMROOT/dump.raw"
truncate -s 16G "$VMROOT/artifacts.raw"
```

```sh
md=$(sudo mdconfig -a -t vnode -f "$VMROOT/artifacts.raw")
sudo gpart create -s mbr "$md"
sudo gpart add -a 1m -t fat32 "$md"
sudo newfs_msdos -F 32 -L DUMPS "/dev/${md}s1"
sudo mdconfig -d -u ${md#md}
```

On non-FreeBSD hosts, use `mkfs.fat -F 32`.

## Guest configuration

The disks must appear in this order in every guest: `vtbd0` root, `vtbd1` raw
dump, `vtbd2` FAT collector (Sometimes `vtbd0` and `vtbd2` get swapped).
Initialize `vtbd1` once:

```sh
gpart create -s gpt vtbd1
gpart add -a 1m -t freebsd-swap -l dump vtbd1
```

Then set the dump device and other configs:

```sh
sysrc dumpdev=/dev/gpt/dump
sysrc dumpon_flags=-Z
sysrc savecore_enable=NO
sysctl debug.minidump=1
sysctl debug.debugger_on_panic=0
sysctl kern.panic_reboot_wait_time=5
dumpon -Z /dev/gpt/dump
dumpon -l
```

The kernel must include DDB and minidump support. `sysctl debug.kdb.enter=1`
only enters DDB; it does not create a dump.

## QEMU commands

Attach root, raw dump, and FAT disks. Do not use `-snapshot`; the guest must
retain the dump across reboot. Device names can be checked with `geom disk
list` and `gpart show` inside the guest.

AMD64:

```sh
qemu-system-x86_64 \
  -machine q35 -cpu qemu64 -accel tcg,thread=multi \
  -smp 2 -m 1024 -nographic \
  -drive if=none,id=root,format=raw,file="$VMROOT/root/amd64.raw" \
  -device virtio-blk-pci,drive=root,bootindex=1 \
  -drive if=none,id=dump,format=raw,file="$VMROOT/dump.raw" \
  -device virtio-blk-pci,drive=dump \
  -drive if=none,id=collect,format=raw,file="$VMROOT/artifacts.raw" \
  -device virtio-blk-pci,drive=collect \
  -netdev user,id=net0,hostfwd=tcp::2200-:22 \
  -device virtio-net-pci,netdev=net0
```

A newly built amd64 image may stop displaying output after:

```text
Loading configured modules...
can't find '/boot/entropy'
can't find '/etc/hostid'
```

These are expected first-boot warnings: `entropy` and `hostid` have not been
saved yet. They are not the reason boot appears to stop. The kernel has
switched to the video console while QEMU's `-nographic` option exposes the
serial console. At the FreeBSD loader menu, escape to the loader prompt and
boot with both consoles enabled:

```text
set console=comconsole,vidconsole
boot
```

After logging in, make the setting persistent and reboot:

```sh
echo 'console="comconsole,vidconsole"' >> /boot/loader.conf
shutdown -r now
```

The missing files are created as part of normal first-boot initialization, so
do not copy shared `entropy` or `hostid` files into VM images.

ARMv7:

```sh
qemu-system-arm -s \
  -machine virt -cpu cortex-a15 -accel tcg,thread=multi \
  -smp 2 -m 1024 -bios /usr/local/share/qemu/edk2-arm-code.fd \
  -nographic \
  -drive if=none,id=root,format=raw,file="$VMROOT/root/armv7.raw" \
  -device virtio-blk-device,drive=root,bootindex=1 \
  -drive if=none,id=dump,format=raw,file="$VMROOT/dump.raw" \
  -device virtio-blk-device,drive=dump \
  -drive if=none,id=collect,format=raw,file="$VMROOT/artifacts.raw" \
  -device virtio-blk-device,drive=collect \
  -netdev user,id=net0,hostfwd=tcp::2201-:22 \
  -device virtio-net-device,netdev=net0
```

ARM64:

```sh
qemu-system-aarch64 -s \
  -machine virt -cpu cortex-a57 -accel tcg,thread=multi \
  -smp 2 -m 1024 -bios /usr/local/share/qemu/edk2-aarch64-code.fd \
  -nographic \
  -drive if=none,id=root,format=raw,file="$VMROOT/root/aarch64.raw" \
  -device virtio-blk-device,drive=root,bootindex=1 \
  -drive if=none,id=dump,format=raw,file="$VMROOT/dump.raw" \
  -device virtio-blk-device,drive=dump \
  -drive if=none,id=collect,format=raw,file="$VMROOT/artifacts.raw" \
  -device virtio-blk-device,drive=collect \
  -netdev user,id=net0,hostfwd=tcp::2202-:22 \
  -device virtio-net-device,netdev=net0
```

RISC-V:

```sh
cp /usr/local/share/qemu/edk2-riscv-vars.fd "$VMROOT/riscv-vars.fd"
qemu-system-riscv64 -s \
  -machine virt,pflash0=pflash0,pflash1=pflash1,acpi=off \
  -accel tcg,thread=multi -smp 2 -m 1024 -nographic \
  -blockdev node-name=pflash0,driver=file,read-only=on,filename=/usr/local/share/qemu/edk2-riscv-code.fd \
  -blockdev node-name=pflash1,driver=file,filename="$VMROOT/riscv-vars.fd" \
  -drive if=none,id=root,format=raw,file="$VMROOT/root/riscv64.raw" \
  -device virtio-blk-device,drive=root,bootindex=1 \
  -drive if=none,id=dump,format=raw,file="$VMROOT/dump.raw" \
  -device virtio-blk-device,drive=dump \
  -drive if=none,id=collect,format=raw,file="$VMROOT/artifacts.raw" \
  -device virtio-blk-device,drive=collect \
  -netdev user,id=net0,hostfwd=tcp::2203-:22 \
  -device virtio-net-device,netdev=net0
```

PowerPC64 (use the matching endian guest image):

```sh
arch=powerpc64               # or powerpc64le
qemu-system-ppc64 -s \
  -machine pseries -cpu power9 -accel tcg,thread=multi \
  -smp 2 -m 1024 -nographic \
  -drive if=none,id=root,format=raw,file="$VMROOT/root/$arch.raw" \
  -device virtio-blk-pci,drive=root,bootindex=1 \
  -drive if=none,id=dump,format=raw,file="$VMROOT/dump.raw" \
  -device virtio-blk-pci,drive=dump \
  -drive if=none,id=collect,format=raw,file="$VMROOT/artifacts.raw" \
  -device virtio-blk-pci,drive=collect \
  -netdev user,id=net0,hostfwd=tcp::2204-:22 \
  -device virtio-net-pci,netdev=net0
```

Use the firmware and boot arguments appropriate for the installed guest.

## Trigger a dump

Inside the guest, after recording state and ensuring the FAT disk is not
mounted:

```sh
uname -a
kldstat
dumpon -l
sync
sysctl debug.kdb.panic=1
```

The guest should dump and reboot automatically. After reboot, stage the dump on
UFS (the `-k` flag keeps the raw dump until export is verified):

```sh
mkdir -p /var/crash
savecore -C /dev/gpt/dump
savecore -vku /var/crash /dev/gpt/dump
ls -lh /var/crash/vmcore.0 /var/crash/info.0
```

If `sysctl debug.kdb.panic=1` enters DDB instead, type `dump` at `db>`, then
allow the guest to reboot. `debug.kdb.enter=1` alone only enters DDB.

## Copy artifacts to the FAT image

Mount the third disk in the guest (normally `/dev/vtbd2s1`):

```sh
mkdir -p /mnt/dump
mount -t msdosfs -o longnames /dev/vtbd2s1 /mnt/dump
arch=<arch>
dest="/mnt/dump/$arch"
mkdir -p "$dest/boot" "$dest/usr/lib/debug"
cp -R /boot/kernel "$dest/boot/kernel"
cp -R /usr/lib/debug/boot "$dest/usr/lib/debug/boot"
cp /var/crash/vmcore.0 "$dest/"
cp /var/crash/info.0 "$dest/"
[ ! -f /var/crash/core.txt.0 ] || cp /var/crash/core.txt.0 "$dest/"
{
  uname -a
  freebsd-version -ku
  echo
  kldstat
  echo
  dumpon -l
  echo
  sysctl debug.minidump
} > "$dest/metadata.txt"
sha256 "$dest/boot/kernel/kernel" \
  "$dest/usr/lib/debug/boot/kernel/kernel.debug" \
  "$dest/vmcore.0" > "$dest/SHA256"
sync
umount /mnt/dump
```

After verifying the copy, clear the reusable dump disk and shut down:

```sh
savecore -c /dev/gpt/dump
shutdown -p now
```

## Extract on the FreeBSD host

```sh
md=$(mdconfig -a -t vnode -f "$VMROOT/artifacts.raw")
mkdir -p "$VMROOT/fat"
mount -t msdosfs -o ro,longnames "/dev/${md}s1" "$VMROOT/fat"
cp -R "$VMROOT/fat/." "$VMROOT/extracted/"
umount "$VMROOT/fat"
mdconfig -d -u ${md#md}
```

Check the dump:

```sh
cd "$VMROOT/extracted/$arch"
sha256 -c SHA256
file vmcore.0
```

## LLDB and KGDB

```sh
cd "$VMROOT/extracted/$arch"
~/llvm/main/build/bin/lldb boot/kernel/kernel -c vmcore.0
```

If LLDB does not locate the debug file automatically:

```lldb
target symbols add usr/lib/debug/boot/kernel/kernel.debug
thread list
thread backtrace all
image lookup -s allproc
```

For KGDB:

```sh
kgdb boot/kernel/kernel vmcore.0
(kgdb) symbol-file usr/lib/debug/boot/kernel/kernel.debug
(kgdb) info threads
(kgdb) thread apply all bt
```

For ARM dumps generated with the ARM relocation-metadata change, rebuild and
install libkvm before testing. New dumps should contain `kernvirtaddr`; old
dumps cannot recover a relocation that was not recorded.
