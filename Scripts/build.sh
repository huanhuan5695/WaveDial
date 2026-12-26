#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
prefix="${BREW_PREFIX:-$(brew --prefix)}"
if [[ ! -f "$prefix/opt/librtlsdr/lib/librtlsdr.a" || ! -f "$prefix/opt/libusb/lib/libusb-1.0.a" ]]; then
  echo 'Install dependencies with brew install librtlsdr libusb' >&2
  exit 1
fi
mkdir -p .build dist
export MACOSX_DEPLOYMENT_TARGET=14.0
clang -std=c11 -O3 -ffp-contract=fast -fno-math-errno -Wall -Wextra -I"$prefix/opt/librtlsdr/include" -c Sources/Engine/Receiver.c -o .build/Receiver.o
opts=(-target "$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" -swift-version 5 -module-cache-path "$PWD/.build/modules" -I "$prefix/opt/librtlsdr/include" -import-objc-header Sources/Engine/Receiver.h -framework Accelerate -framework IOKit -framework Security -framework CoreFoundation -framework AVFoundation .build/Receiver.o "$prefix/opt/librtlsdr/lib/librtlsdr.a" "$prefix/opt/libusb/lib/libusb-1.0.a" -lsqlite3)
if [ "${1:-}" = test ]; then
  clang -std=c11 -O2 -Wall -Wextra -I"$prefix/opt/librtlsdr/include" -ISources/Engine -framework Accelerate .build/Receiver.o Tests/StreamLifecycle.c -o .build/stream-tests
  .build/stream-tests
  clang -std=c11 -O3 -Wall -Wextra -I"$prefix/opt/librtlsdr/include" -ISources/Engine -framework Accelerate -framework IOKit -framework CoreFoundation -framework Security .build/Receiver.o Tests/Broadcast.c "$prefix/opt/librtlsdr/lib/librtlsdr.a" "$prefix/opt/libusb/lib/libusb-1.0.a" -o .build/broadcast
  .build/broadcast
  clang -std=c11 -O3 -Wall -Wextra -I"$prefix/opt/librtlsdr/include" -ISources/Engine -framework Accelerate -framework IOKit -framework CoreFoundation -framework Security .build/Receiver.o Tests/Shortwave.c "$prefix/opt/librtlsdr/lib/librtlsdr.a" "$prefix/opt/libusb/lib/libusb-1.0.a" -o .build/testam
  .build/testam
  clang -std=c11 -O3 -Wall -Wextra -I"$prefix/opt/librtlsdr/include" -ISources/Engine -framework Accelerate .build/Receiver.o Tests/MediumWave.c -o .build/testmw
  .build/testmw
  swiftc -O "${opts[@]}" Sources/Radio/{Tuning,MediumWave,AirTraffic,Patrol,Guide,Library,Playback}.swift Tests/{Checks,FieldTests}.swift -o .build/checks
  .build/checks
  exit 0
fi
app="${RADIO_BUILD_DIR:-dist}/WaveDial.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
swiftc -O "${opts[@]}" Sources/Radio/*.swift -o "$app/Contents/MacOS/WaveDial"
cp LICENSE THIRD_PARTY.md docs/licenses/GPL-3.0.txt Sources/Resources/Land.json "$app/Contents/Resources/"
cp Sources/Info.plist "$app/Contents/"
cp "$prefix/opt/librtlsdr/COPYING" "$app/Contents/Resources/COPYING-rtl-sdr.txt"
cp "$prefix/opt/libusb/COPYING" "$app/Contents/Resources/COPYING-libusb.txt"
if [ -e Scripts/Icon.swift ]; then
  swift -module-cache-path "$PWD/.build/modules" Scripts/Icon.swift
  cp .build/Radio.icns "$app/Contents/Resources/Radio.icns"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$(cd "$app" && pwd)"
