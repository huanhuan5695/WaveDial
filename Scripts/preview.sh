#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
prefix="${BREW_PREFIX:-$(brew --prefix)}"
mkdir -p .build
clang -std=c11 -O2 -I"$prefix/opt/librtlsdr/include" -c Sources/Engine/Receiver.c -o .build/preview-receiver.o
cp Sources/Resources/Land.json .build/
swiftc -target "$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET}" -swift-version 5 -module-cache-path "$PWD/.build/modules" -I "$prefix/opt/librtlsdr/include" -import-objc-header Sources/Engine/Receiver.h -framework Accelerate -framework IOKit -framework Security -framework CoreFoundation -framework AVFoundation .build/preview-receiver.o "$prefix/opt/librtlsdr/lib/librtlsdr.a" "$prefix/opt/libusb/lib/libusb-1.0.a" -lsqlite3 Sources/Radio/{Tuning,MediumWave,AirTraffic,Patrol,Guide,Library,Playback,Style,MainView,Details,Instruments,Player,Explorer,FieldViews,RadarPanel}.swift Tests/Preview.swift -o .build/preview
.build/preview "$@"
