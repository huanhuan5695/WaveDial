#!/bin/bash
# Build the two release libraries from the upstream archives attached to the release.
set -euo pipefail
cd "$(dirname "$0")/.."
input="$(cd "${1:?Pass the directory containing both upstream archives}" && pwd)"
(
  cd "$input"
  shasum -a 256 -c <<'SUMS'
f407de0b6dce19e81694814e363e8890b6ab2c287c8d64c27a03023e5702fb42  librtlsdr-2.0.2.tar.gz
fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf  libusb-1.0.30.tar.bz2
SUMS
)
mkdir -p .build
root="$(mktemp -d "$PWD/.build/deps.XXXXXX")"
prefix="$PWD/.build/release-libs"
export MACOSX_DEPLOYMENT_TARGET=14.0
tar -xjf "$input/libusb-1.0.30.tar.bz2" -C "$root"
tar -xzf "$input/librtlsdr-2.0.2.tar.gz" -C "$root"
usb="$root/libusb-1.0.30"
rtl="$root/librtlsdr-2.0.2"
(
  cd "$usb"
  ./configure --disable-shared --enable-static --disable-dependency-tracking --prefix="$prefix/opt/libusb"
  make -j4
  make install
  cp COPYING "$prefix/opt/libusb/"
)
cmake -S "$rtl" -B "$root/build" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=TRUE -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DLIBUSB_INCLUDE_DIRS="$prefix/opt/libusb/include/libusb-1.0" \
  -DLIBUSB_LIBRARIES="$prefix/opt/libusb/lib/libusb-1.0.a"
cmake --build "$root/build" --target rtlsdr_static --parallel 4
mkdir -p "$prefix/opt/librtlsdr/lib" "$prefix/opt/librtlsdr/include"
cp "$root/build/src/librtlsdr.a" "$prefix/opt/librtlsdr/lib/"
cp "$rtl/include/rtl-sdr.h" "$rtl/include/rtl-sdr_export.h" "$prefix/opt/librtlsdr/include/"
cp "$rtl/COPYING" "$prefix/opt/librtlsdr/"
echo 'Ready. Run BREW_PREFIX="$PWD/.build/release-libs" Scripts/build.sh'
