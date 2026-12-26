[![WaveDial — From FM to flight paths. A classic radio dial on macOS with an RTL-SDR.](docs/images/wavedial.png)](https://github.com/huanhuan5695/WaveDial/releases/latest)

<p align="center">
  <a href="README.zh-CN.md"><strong>简体中文</strong></a> ·
  <a href="https://github.com/huanhuan5695/WaveDial/releases/download/v2.6.0/WaveDial-2.6.0-macOS-arm64.zip"><strong>Download for Apple silicon</strong></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="https://github.com/huanhuan5695/WaveDial/releases">Releases</a>
</p>

# WaveDial

Plug an RTL-SDR into your Mac, scan the FM band and click a station to listen. When you're curious about the planes overhead, switch the same receiver to 1090 MHz and watch aircraft positions appear on a local map.

WaveDial pairs a classic tuning dial and needle meter with a native SwiftUI interface and a C signal processing engine. **The app currently uses Simplified Chinese.** The [control guide](#first-listen) below translates the essentials.

## First listen

You need an Apple silicon Mac, a compatible RTL-SDR USB receiver and an antenna. The [v2.6.0 app](https://github.com/huanhuan5695/WaveDial/releases/tag/v2.6.0) includes the USB and radio libraries. It targets macOS 14 or later and was built and tested on macOS 26. The download is ad hoc signed and has no Apple notarization. If macOS blocks it, you can [build locally](#build-from-source).

1. Unzip **WaveDial.app**, move it to Applications and open it. Connect the receiver and close other apps using it. WaveDial starts silent.
2. Choose **FM** and click **精细搜台** (scan). The receiver checks candidates again before saving them. Click a row in **本次** (latest scan) to listen. Use **待确认** to audition weaker signals.
3. Press **⌘← / ⌘→** to step through the list. Click **频谱** (spectrum) to tune from the waterfall, or press **⌘2** for the mini player.

[Open the full-size tuning panel](docs/images/desktop.png) · [中文操作指南](docs/guide.zh-CN.md)

## Go beyond FM

| **Which channels are active?** | **What's flying overhead?** |
| --- | --- |
| [![Hourly activity by frequency](docs/images/heat.png)](docs/images/heat.png) | [![Offline radar with simulated aircraft](docs/images/radar.png)](docs/images/radar.png) |
| **⌘3 → 智能守听** scans a preset, pauses on activity and resumes after silence. **活动热图** shows the share of samples above threshold over 24 hours. | **⌘3 → 飞机雷达 → 启动雷达** decodes 1090 MHz ADS-B DF17 locally. Position fixes require matching airborne position frames. For observation only. |

*Screenshots use demo data. A single receiver handles one task at a time. Stop monitoring or radar to return to the previous station.*

- **Listen across bands.** FM stereo, RDS, medium wave, shortwave, VHF and UHF with WFM, AM, NFM, USB and LSB. Reception depends on the tuner, antenna and conditions. Below 28.8 MHz, check your receiver's upconverter, direct sampling or driver settings first.
- **Find a weak signal.** Compare repeated scans, see the measured frequency offset and try synchronous AM. A carrier alone can land in the review list. The score is a reception estimate.
- **Keep your own log.** Stations, favorites, listening history and signal samples stay on your Mac. Local history can be disabled in **设置 → 电台与隐私**. Audio is never recorded. The offline map needs no account. Apple Maps is optional and uses a network connection.

Receive only signals you are permitted to listen to. The hardware is used for reception only.

## Build from source

Install Apple Command Line Tools and [Homebrew](https://brew.sh/). The release was built with Swift 6.3 in Swift 5 language mode.

```sh
git clone https://github.com/huanhuan5695/WaveDial.git
cd WaveDial
brew install librtlsdr libusb
Scripts/build.sh
open dist/WaveDial.app
```

**No radio yet?** Run `Scripts/build.sh test` to exercise the DSP and database with synthetic signals and local fixtures. In a macOS desktop session, `Scripts/preview.sh` renders sample windows into `.build/` without starting reception.

## Help test a receiver

If WaveDial worked with your dongle, [share the model and band you tested](https://github.com/huanhuan5695/WaveDial/issues/new?template=receiver.yml). Successful reports and failures both help the next listener. [Contributions](CONTRIBUTING.md) in English or Chinese are welcome. If you'd like to find WaveDial again, star the project on GitHub.

## License

Original WaveDial source and artwork are [Apache-2.0](LICENSE). The packaged app includes statically linked libraries and is distributed under [GPL-3.0](docs/licenses/GPL-3.0.txt). See [dependencies, data credits and exact rebuild instructions](THIRD_PARTY.md).
