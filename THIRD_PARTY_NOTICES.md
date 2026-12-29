# Third-party components

The release DMG bundles `ffmpeg` and `ffprobe` built by [`build_ffmpeg.sh`](build_ffmpeg.sh)
(static, arm64, macOS 14+). They contain:

| Component | Version | License | Source |
|---|---|---|---|
| FFmpeg | 9.0.2 | GPL-3.0-or-later (built with `--enable-gpl --enable-version3`) | https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz |
| x264 | r3222 | GPL-2.0-or-later | https://code.videolan.org/videolan/x264 |
| LAME | 4.0 | LGPL-2.0-or-later | https://lame.sourceforge.io |
| mpg123 | 1.33.7 | LGPL-2.1-or-later | https://www.mpg123.de |
| dav1d | 1.5.5 | BSD-2-Clause | https://code.videolan.org/videolan/dav1d |

The exact build configuration is in `build_ffmpeg.sh`; running it reproduces the bundled
binaries from the sources above (x264, LAME and mpg123 static libraries come from Homebrew;
dav1d is built from its source tarball, checked against the Homebrew formula's SHA-256).

## yt-dlp (not bundled)

Download by link uses [yt-dlp](https://github.com/yt-dlp/yt-dlp) (Unlicense, public domain). It is not part of
the repository or the release packages: on first use the app downloads the official binary
(`yt-dlp_macos`, `yt-dlp_linux`, `yt-dlp_linux_aarch64`) from the latest yt-dlp GitHub release, checks it against
that release's `SHA2-256SUMS`, and keeps it in `~/Library/Application Support/iPod Converter/bin` (Mac) or
`~/.local/share/ipod-converter/bin` (Linux). A copy older than a week is replaced with the current release.

## Windows version

The Windows zips (`iPod-Converter-<version>-Windows-x64.zip` / `-arm64.zip`) bundle:

| Component | Version | License | Source |
|---|---|---|---|
| FFmpeg (`engine\ffmpeg.exe`, `engine\ffprobe.exe` and the `av*.dll`, `sw*.dll` libraries next to them) | n8.1 GPL shared build by BtbN (`ffmpeg-n8.1-latest-win64-gpl-shared` / `-winarm64-gpl-shared`) | GPL-3.0-or-later | https://github.com/BtbN/FFmpeg-Builds (build scripts and the sources of every included library); FFmpeg: https://ffmpeg.org |
| Swift runtime and Foundation (linked into `engine\iPodConverter.exe`) | 6.4.3 | Apache-2.0 with Runtime Library Exception | https://github.com/swiftlang |
| Windows App SDK / WinUI 3 | 2.6.5 | MIT | https://github.com/microsoft/WindowsAppSDK |
| .NET runtime | 9 | MIT | https://github.com/dotnet/runtime |

`build_windows.ps1` rebuilds the window and the engine from this repository; the FFmpeg binaries are taken unchanged
from the BtbN release named above.

iPod, iPod classic, iPod nano, iPod touch, Apple Music and iTunes are trademarks of Apple Inc.
This project is not affiliated with or endorsed by Apple.

Online services used at runtime (optional, can be turned off in the app):
- iTunes Search API — filling missing track tags and covers
- TVmaze (https://www.tvmaze.com) — posters of TV series; data licensed under
  [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)
- Wikipedia (https://www.wikipedia.org) — film posters; most are non-free images owned by the film's rights holders,
  the app only downloads them to the user's own computer and does not distribute them
- LRCLIB (lrclib.net) — synced lyrics

## dav1d license

```
Copyright © 2018-2025, VideoLAN and dav1d authors
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
