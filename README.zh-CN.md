[![WaveDial · 在 Mac 上转动旋钮，从本地广播听到天空](docs/images/wavedial.png)](https://github.com/huanhuan5695/WaveDial/releases/latest)

<p align="center">
  <a href="README.md">English</a> ·
  <a href="https://github.com/huanhuan5695/WaveDial/releases/download/v2.6.0/WaveDial-2.6.0-macOS-arm64.zip"><strong>下载 Apple 芯片版</strong></a> ·
  <a href="docs/guide.zh-CN.md">完整使用指南</a> ·
  <a href="https://github.com/huanhuan5695/WaveDial/releases">版本记录</a>
</p>

# WaveDial 无线电收音机

给 Mac 接上一支 RTL-SDR 和天线，点一下「精细搜台」，把本地电台存进台库。想知道窗外飞过的是哪架飞机？按 ⌘3，切到「飞机雷达」，就能用同一支接收器解码附近的 ADS-B 广播。

界面沿用了早期 iOS 的金属旋钮、液晶刻度和指针表。前端用 SwiftUI，信号处理用 C。应用目前提供简体中文界面。

## 第一次收听

准备一台 Apple 芯片 Mac、兼容 RTL-SDR 的 USB 接收器和适合目标波段的天线。[v2.6.0 安装包](https://github.com/huanhuan5695/WaveDial/releases/tag/v2.6.0) 已包含接收器和 USB 依赖。构建目标为 macOS 14 及以上，实测环境为 macOS 26。应用使用本地临时签名，未经过 Apple 公证。若系统拦截，可按下方说明从源码构建。

1. 解压后把 **WaveDial.app** 拖到「应用程序」，退出占用同一接收器的其他软件。打开 WaveDial，接上设备，默认保持静音。
2. 选 **FM → 精细搜台**。复测完成后自动保存结果，点「本次」列表中的一行就能收听。「待确认」里可以试听较弱的信号。
3. 用 **⌘← / ⌘→** 切台。点击「频谱」可以直接在瀑布图上选频，按 **⌘2** 可以打开迷你播放器。

[放大查看调谐面板](docs/images/desktop.png) · [查看搜台算法、硬件设置与快捷键](docs/guide.zh-CN.md)

## 换个波段玩一玩

| **哪些频率最活跃？** | **刚刚飞过的是哪架飞机？** |
| --- | --- |
| [![分小时频率活动热图](docs/images/heat.png)](docs/images/heat.png) | [![本地解码的飞机雷达界面](docs/images/radar.png)](docs/images/radar.png) |
| **⌘3 → 智能守听**。遇到信号暂停，安静后继续扫描。「活动热图」展示 24 小时内各频率的采样达标比例。 | **⌘3 → 飞机雷达 → 启动雷达**。本地解码 1090 MHz ADS-B DF17 广播，配对定位报文后在离线地图上显示飞机。仅供观察。 |

*图片来自应用演示数据。每台接收器一次执行一项任务，停止守听或雷达后会恢复原来的频率和播放状态。*

- **跨波段调谐**。支持 FM 立体声和 RDS、中波、短波、VHF、UHF，提供 WFM、AM、NFM、USB、LSB 五种解调模式。实际覆盖取决于硬件、天线和传播条件。低于 28.8 MHz 时，请先根据设备选择上变频、直采或驱动处理。
- **寻找弱台**。查看多次复测结果、频偏和调制特征，在中短波尝试同步检波。只有载波的信号可能进入「待确认」，接收评分仅供参考。
- **本机保存**。台库、收藏、收听日志和信号历史都留在本机。可在「设置 → 电台与隐私」中关闭记录。应用不录音，离线地图无需账户，手动选择 Apple 地图时会联网。

请仅接收当地允许收听的信号。WaveDial 只接收，不发射。

## 从源码构建

先安装 Apple 命令行开发工具和 [Homebrew](https://brew.sh/)。发布版使用 Swift 6.3 编译器和 Swift 5 语言模式。

```sh
git clone https://github.com/huanhuan5695/WaveDial.git
cd WaveDial
brew install librtlsdr libusb
Scripts/build.sh
open dist/WaveDial.app
```

**没有接收器也能体验界面**。在 macOS 桌面会话运行 `Scripts/preview.sh`，即可在 `.build/` 查看演示截图。运行 `Scripts/build.sh test` 可用合成信号与临时数据库验证算法。

## 一起完善接收器兼容性

欢迎[分享你的接收器型号和测试波段](https://github.com/huanhuan5695/WaveDial/issues/new?template=receiver.yml)，成功和失败的记录都能帮到下一位用户。也欢迎按[贡献指南](CONTRIBUTING.md)提交改进。如果喜欢这台收音机，点一下右上角的 **Star** 就能收藏项目。

## 开源许可

WaveDial 原创源码和美术资源使用 [Apache-2.0](LICENSE)。包含静态链接依赖的应用整体按 [GPL-3.0](docs/licenses/GPL-3.0.txt) 分发。[第三方说明](THIRD_PARTY.md)列出了依赖、资料来源与发布版构建步骤。
