#!/bin/sh
#
# build-cfi-vms.sh [output-directory]
#

set -eu

SRCTOP=${SRCTOP:-/home/mchoo/freebsd/src}
VMROOT=${1:-/home/mchoo/cfi-vms}
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}
VMSIZE=${VMSIZE:-8g}
ARCHES=${ARCHES:-"amd64 arm arm64 ppc64be ppc64le riscv"}

if [ ! -f "$SRCTOP/Makefile" ]; then
      echo "Invalid SRCTOP: $SRCTOP" >&2
      exit 1
fi

mkdir -p "$VMROOT/root"

build_arch()
{
      name=$1

      case "$name" in
      amd64)
              target=amd64
              target_arch=amd64
              kernconf=GENERIC
              ;;
      arm)
              target=arm
              target_arch=armv7
              kernconf=GENERIC
              ;;
      arm64)
              target=arm64
              target_arch=aarch64
              kernconf=GENERIC
              ;;
      ppc64be)
              target=powerpc
              target_arch=powerpc64
              kernconf=GENERIC64
              ;;
      ppc64le)
              target=powerpc
              target_arch=powerpc64le
              kernconf=GENERIC64LE
              ;;
      riscv)
              target=riscv
              target_arch=riscv64
              kernconf=GENERIC
              ;;
      *)
              echo "Unknown architecture: $name" >&2
              return 1
              ;;
      esac

      echo
      echo "===> Building $name"
      echo "     TARGET=$target"
      echo "     TARGET_ARCH=$target_arch"
      echo "     KERNCONF=$kernconf"

      make -C "$SRCTOP" -j"$JOBS" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          WITH_DEBUG_FILES=yes \
          WITH_KERNEL_SYMBOLS=yes \
          buildworld

      make -C "$SRCTOP" -j"$JOBS" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          KERNCONF="$kernconf" \
          WITH_KERNEL_SYMBOLS=yes \
          buildkernel

      #
      # vm-image is represented by a stamp file. Clean the target-specific
      # release directory so rerunning this script rebuilds the image.
      #
      make -C "$SRCTOP/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          KERNCONF="$kernconf" \
          NO_ROOT=yes \
          WITH_VMIMAGES=yes \
          WITHOUT_QEMU=yes \
          VMFORMATS=raw \
          VMFSLIST=ufs \
          clean

      make -C "$SRCTOP/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          KERNCONF="$kernconf" \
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

      relobj=$(make -C "$SRCTOP/release" \
          TARGET="$target" \
          TARGET_ARCH="$target_arch" \
          -V .OBJDIR)

      image="$relobj/vm.ufs.raw"
      output="$VMROOT/root/$name.raw"

      if [ ! -f "$image" ]; then
              echo "VM image was not created: $image" >&2
              return 1
      fi

      cp -p "$image" "$output"

      echo "===> Created $output"
      ls -lh "$output"
}

for arch in $ARCHES; do
      build_arch "$arch"
done

echo
echo "All VM images:"
ls -lh "$VMROOT/root"
