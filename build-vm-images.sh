#!/bin/sh
#
# Usage: build-vm-images.sh [VMROOT=path] [SRCROOT=path] [JOBS=count] [VMSIZE=size] [ARCHES=list]
#

set -efu

for arg do
      case "$arg" in
      VMROOT=?*) VMROOT=${arg#*=} ;;
      SRCROOT=?*) SRCROOT=${arg#*=} ;;
      JOBS=*) JOBS=${arg#*=} ;;
      VMSIZE=*) VMSIZE=${arg#*=} ;;
      ARCHES=*) ARCHES=${arg#*=} ;;
      *)
              printf 'Usage: %s [VMROOT=path] [SRCROOT=path] [JOBS=count] [VMSIZE=size] [ARCHES=list]\n' "$0" >&2
              exit 1
              ;;
      esac
done

VMROOT=${VMROOT:-/home/mchoo/vm-images}
SRCROOT=${SRCROOT:-/home/mchoo/freebsd/src}
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}
VMSIZE=${VMSIZE:-8g}
ARCHES=${ARCHES:-"amd64/GENERIC armv7/GENERIC aarch64/GENERIC
powerpc64/GENERIC64 powerpc64le/GENERIC64LE riscv64/GENERIC"}

if [ ! -f "$SRCROOT/Makefile" ]; then
      echo "Invalid SRCROOT: $SRCROOT" >&2
      exit 1
fi

parse_arch()
{
      target_arch=${1%%/*}
      case "$1" in
      */*/*)
              echo "Invalid ARCHES entry: $1 (expected arch or arch/kernconf)" >&2
              return 1
              ;;
      */*) kernconf=${1#*/} ;;
      *)   kernconf= ;;
      esac

      case "$target_arch" in
      amd64) target=amd64 ;;
      armv7) target=arm ;;
      aarch64) target=arm64 ;;
      powerpc64|powerpc64le) target=powerpc ;;
      riscv64) target=riscv ;;
      *)
              echo "Unknown architecture: $target_arch" >&2
              return 1
              ;;
      esac
}

check_arch()
{
      parse_arch "$1" || return 1
      [ -n "$kernconf" ] || return 0

      kernconf_path="$SRCROOT/sys/$target/conf/$kernconf"
      if [ ! -f "$kernconf_path" ]; then
              printf 'Kernel configuration not found: %s\n' "$kernconf_path" >&2
              return 1
      fi
}

build_arch()
{
      parse_arch "$1" || return 1
      echo
      echo "===> Building $target_arch${kernconf:+/$kernconf}"
      echo "     TARGET=$target"
      echo "     TARGET_ARCH=$target_arch"

      set --
      if [ -n "$kernconf" ]; then
              set -- "KERNCONF=$kernconf"
      fi

      make -C "$SRCROOT" -j"$JOBS" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          WITH_DEBUG_FILES=yes \
          WITH_KERNEL_SYMBOLS=yes \
          buildworld

      make -C "$SRCROOT" -j"$JOBS" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          "$@" \
          WITH_KERNEL_SYMBOLS=yes \
          buildkernel

      #
      # vm-image is represented by a stamp file. Clean the target-specific
      # release directory so rerunning this script rebuilds the image.
      #
      make -C "$SRCROOT/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          "$@" \
          NO_ROOT=yes \
          WITH_VMIMAGES=yes \
          WITHOUT_QEMU=yes \
          VMFORMATS=raw \
          VMFSLIST=ufs \
          clean

      make -C "$SRCROOT/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          "$@" \
          NOPKGBASE=yes \
          NOPORTS=yes \
          NO_ROOT=yes \
          NOSRC=yes \
          WITHOUT_QEMU=yes \
          WITH_VMIMAGES=yes \
          VMFORMATS=raw \
          VMFSLIST=ufs \
          VMSIZE="$VMSIZE" \
          WITH_DEBUG_FILES=yes \
          WITH_KERNEL_SYMBOLS=yes \
          vm-image

      relobj=$(make -C "$SRCROOT/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          -V .OBJDIR)

      image="$relobj/vm.ufs.raw"
      output="$VMROOT/root/$target_arch.raw"

      if [ ! -f "$image" ]; then
              echo "VM image was not created: $image" >&2
              return 1
      fi

      cp -p "$image" "$output"

      echo "===> Created $output"
      ls -lh "$output"
}

for entry in $ARCHES; do
      check_arch "$entry"
done

mkdir -p "$VMROOT/root"

for entry in $ARCHES; do
      build_arch "$entry"
done

echo
echo "All VM images:"
ls -lh "$VMROOT/root"
