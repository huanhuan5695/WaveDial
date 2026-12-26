# Contributing to WaveDial

English and Chinese are both welcome. 欢迎用中文或英文提交反馈与代码。

## Start with a small change

- [Share a receiver report](https://github.com/huanhuan5695/WaveDial/issues/new?template=receiver.yml) with the hardware, antenna, band and outcome.
- Help translate the [Chinese controls](docs/guide.zh-CN.md) or add one short troubleshooting example. The application currently uses Chinese strings.
- Reproduce a scan, DSP or storage bug with synthetic input. Add a regression test to the same pull request.

Do not include receiver serial numbers, real listening logs, location data, raw captures or private audio. 请勿上传真实台库、坐标、序列号或私人通信内容。Use fictitious records for screenshots.

## Develop on macOS

With Apple Command Line Tools and Homebrew installed, run the following from your checkout.

```sh
brew install librtlsdr libusb
Scripts/build.sh test
Scripts/build.sh
```

The offline suite covers stream cancellation, short reads, FM stereo and RDS, AM carrier checks, medium-wave scans, ADS-B decoding, activity tracking and SQLite persistence. No USB receiver is needed. Hardware checks are opt-in. Close other SDR applications before using a receiver. The CLI scan option `--save` writes to your actual station library.

For interface changes, run `Scripts/preview.sh` in a macOS desktop session. Inspect the demo images in `.build/` before copying any into `docs/images/`. After a build and preview, `swift Scripts/Cover.swift` renders the cover. Use only the default synthetic fixtures for public images.

| Directory | What lives there |
| --- | --- |
| [Sources/Engine](Sources/Engine) | C streaming, demodulation, spectrum analysis and signal checks |
| [Sources/Radio](Sources/Radio) | SwiftUI controls, tuning, playback, SQLite, monitoring and aircraft views |
| [Tests](Tests) | Synthetic RF inputs, test receiver, database checks and UI previews |
| [Scripts](Scripts) | Build, dependency and artwork tools |

## Send a pull request

Describe the change, how you tested it and which hardware you used, if any. Mention any new dependencies and their licenses. A comparison screenshot helps with visual changes. Keep unrelated refactors separate.

提交前请运行离线测试，并说明改动、验证方法和测试环境。涉及硬件时请写清型号和波段。界面修改欢迎附上使用演示数据的截图。
