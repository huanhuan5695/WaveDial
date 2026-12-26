# WaveDial distribution notes

## Source and application

The original WaveDial code and artwork in this repository are offered under the [Apache License 2.0](LICENSE). The external radio and USB libraries retain their own licenses.

The macOS application combines WaveDial with static builds of **librtlsdr** and **libusb**. The combined executable is distributed under the [GNU General Public License version 3](docs/licenses/GPL-3.0.txt), without warranty. See the [Apache Software Foundation compatibility notes](https://www.apache.org/licenses/GPL-compatibility.html) and [GPL section 6](https://www.gnu.org/licenses/gpl-3.0.html#section6). The app includes the license texts in `Contents/Resources`.

| Component | Upstream | License and attribution |
| --- | --- | --- |
| librtlsdr 2.0.2 | [Source](https://github.com/steve-m/librtlsdr/tree/v2.0.2) | GPL-2.0-or-later · Steve Markgraf, Dimitri Stolnikov and other rtl-sdr contributors |
| libusb 1.0.30 | [Source](https://github.com/libusb/libusb/tree/v1.0.30) | LGPL-2.1-or-later · libusb authors and contributors |
| Land outlines | [Natural Earth 1:110m Land](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_110m_land.geojson) | [Public domain](https://www.naturalearthdata.com/about/terms-of-use/) · coordinates rounded to three decimal places in Land.json |

The [v2.6.0 release](https://github.com/huanhuan5695/WaveDial/releases/tag/v2.6.0) provides corresponding source at no charge. Download the WaveDial **Source code** archive for the tag and the two unmodified upstream archives, `librtlsdr-2.0.2.tar.gz` and `libusb-1.0.30.tar.bz2`. Keep both upstream archives together. With Apple Command Line Tools and CMake installed, run the following from the extracted WaveDial directory.

```sh
Scripts/build-deps.sh /path/to/archives
export BREW_PREFIX="$PWD/.build/release-libs"
Scripts/build.sh test
Scripts/build.sh
```

The first script checks the archive hashes, builds the two libraries and prints their location. To relink with a modified library, replace the appropriate headers and static archive under `$BREW_PREFIX/opt` before running the last command. The build creates an ad hoc signed application and does not require a private signing key.

## Data and technical references

- The [Chinese guide](docs/guide.zh-CN.md) lists the public sources for the city frequency entries, seasonal KBS schedules, WWV and the RDS standard. The tables are small offline references and may go out of date.
- The ADS-B decoder and tests refer to the worked examples in Junzi Sun's *The 1090 Megahertz Riddle* on [airborne position](https://mode-s.org/1090mhz/content/ads-b/3-airborne-position.html), [velocity](https://mode-s.org/1090mhz/content/ads-b/5-airborne-velocity.html) and [error control](https://mode-s.org/1090mhz/content/ads-b/8-error-control.html).
