<div align="center">
  <img src="assets/branding/mjolnir_mark.png" width="88" height="88" alt="Mjolnir Logo">
  <h1>Mjolnir</h1>
  <p><strong>适用于 macOS 和 Windows 的 Android 设备管理工具</strong></p>
  <p>连接、管理、传文件、投屏与安装应用，一个窗口完成。</p>
  <p>
    <a href="https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-macos-universal.dmg"><strong>下载 macOS 安装包</strong></a>
    &nbsp;·&nbsp;
    <a href="https://github.com/yeqiu/Mjolnir/releases/download/windows-d4c74117f0a2/Mjolnir-1.0.0-windows-x64.zip"><strong>下载 Windows 便携包</strong></a>
    &nbsp;·&nbsp;
    <a href="https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-android.apk">下载 Android App</a>
    &nbsp;·&nbsp;
    <a href="https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/SHA256SUMS.txt">SHA-256 校验</a>
  </p>
</div>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-111827?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Windows-x64-0078D4?style=flat-square" alt="Windows x64">
  <img src="https://img.shields.io/badge/Android-11%2B-3DDC84?style=flat-square&amp;logo=android&amp;logoColor=white" alt="Android 11+">
  <img src="https://img.shields.io/badge/Flutter-Desktop-027DFD?style=flat-square&amp;logo=flutter&amp;logoColor=white" alt="Flutter">
</p>

Mjolnir 是一个基于 Flutter 的跨平台 Android 设备管理工具，内置 ADB，并附带可选的 Android 伴侣应用。它可以帮助你发现和连接 USB / 无线设备，并在同一窗口中完成截图、录屏、文件管理、媒体传输、APK 安装和 scrcpy 投屏。

当前版本：`v1.0.0+1`。发布版已内置 ADB，并支持在应用内下载、校验和管理 scrcpy。

## 界面

### 设备管理

![Mjolnir 设备管理界面](docs/images/mjolnir-devices.png)

集中展示已连接设备、Android 版本、存储、电量与连接方式，支持 USB、手动连接以及 Android 11+ 无线调试配对。

### 设备快捷功能

![Mjolnir 设备快捷功能页面](docs/images/mjolnir-device-actions.png)

在设备详情页中快速完成截图、录屏、清除数据并重启、查看当前 Activity、卸载应用、导出 APK，也可以将 APK 拖入窗口直接安装。

设备详情页的「应用管理」按非系统应用和系统应用查看已安装的应用，支持导出 APK 和单独清除缓存。仅非系统应用允许卸载。清除缓存需要设备支持 ADB 缓存清理，不会清除应用数据。

### Android 伴侣应用

<p align="center">
  <img src="docs/images/mjolnir-android-app.png" width="320" alt="Mjolnir Android 伴侣应用">
</p>

Android 伴侣应用会自动识别已连接的电脑，显示当前 USB / Wi-Fi 连接状态，并提供图片与视频的批量传输入口。

## 功能亮点

### 设备连接与管理

- 内置 ADB，无需手动配置 `PATH`
- 支持 USB 连接、手动连接、配对码配对和二维码扫码配对
- 支持 Android 11+ 无线调试以及 USB 切换无线连接
- 自动合并重复的 USB / 无线 ADB 连接，过滤离线和过期传输
- 每 5 秒检查设备在线状态，并清理失效的端口转发
- 自动保存连接历史；断开连接不会删除记录，可在历史中重新连接或主动移除
- 展示 Android 版本、电量、存储、网络和连接方式等信息
- 支持为设备设置昵称，或右键、拖入图片更换自定义圆形图标

### 快捷操作

- 保存当前屏幕截图到缓存目录
- 录制最长 3 分钟的屏幕视频
- 清除当前前台应用数据并重新启动
- 查看当前前台应用与 Activity
- 卸载当前前台应用及其数据
- 导出当前应用 APK；分体 APK 会打包为 ZIP
- 将 APK 拖入设备详情页即可安装，并显示可读的失败原因

### 文件与媒体管理

- 内置 ADB 文件管理器，支持浏览、上传、下载、新建目录、重命名、删除以及多选批量复制 / 删除
- 基于 Android MediaStore 的相册视图，默认按时间倒序显示
- 支持按“全部 / 图片 / 视频”筛选
- 右键将媒体文件复制到剪贴板；双击时，macOS 使用快速查看，Windows 使用系统默认应用打开
- 支持多选媒体并批量复制到本地 `fromAndroid` 目录

### scrcpy 投屏

- 支持下载、断点续传与校验 scrcpy
- 在桌面端直接启动和停止投屏
- 启动后自动将投屏窗口切到前台
- 设备详情页与投屏操作集中管理，无需手动拼接命令

### Android 伴侣应用

- 自动发现已连接的桌面端，并显示主机名与 macOS 信息
- 展示 USB / Wi-Fi 连接状态
- 支持多选和拖选图片、视频
- 通过 ADB 批量传输到桌面端 `fromAndroid` 目录
- 提供传输进度和完成通知

### 本地工作区

桌面端默认使用 `~/Downloads/mjolnir/` 管理工作文件：

```text
~/Downloads/mjolnir/
├── fromAndroid/
├── cache/
│   ├── media/
│   ├── screenshots/
│   └── recordings/
└── mobile/
```

文件管理、相册媒体、截图和录屏都会按照类型保存到对应目录。

## 使用要求

- **桌面端：** macOS 15 或更高版本，或 Windows x64
- **Android 设备：** Android 11 或更高版本
- 需要在手机的“开发者选项”中开启“USB 调试”
- 使用无线配对时，需要 Android 11+ 的“无线调试”功能
- 直接使用发布版不需要安装 Flutter、Xcode 或 Android Studio

## 下载与安装

Windows 便携包通过 [GitHub Releases](https://github.com/yeqiu/Mjolnir/releases) 发布，macOS 和 Android 安装包位于 [`build/releases/v1.0.0+1/`](build/releases/v1.0.0+1/)。

| 平台 | 安装包 | 说明 |
| --- | --- | --- |
| macOS 15+ | [Mjolnir-1.0.0-macos-universal.dmg](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-macos-universal.dmg) | Universal 安装包，同时支持 Apple 芯片与 Intel Mac |
| Windows x64 | [Mjolnir-1.0.0-windows-x64.zip](https://github.com/yeqiu/Mjolnir/releases/download/windows-d4c74117f0a2/Mjolnir-1.0.0-windows-x64.zip) | 便携版，完整解压后运行 `mjolnir.exe` · [SHA-256](https://github.com/yeqiu/Mjolnir/releases/download/windows-d4c74117f0a2/Mjolnir-1.0.0-windows-x64.zip.sha256) |
| Android 11+ | [Mjolnir-1.0.0-android.apk](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-android.apk) | 可选的 Android 伴侣应用 |
| 校验文件 | [SHA256SUMS.txt](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/SHA256SUMS.txt) | macOS 和 Android 安装包的 SHA-256 校验值 |

<a id="windows-x64"></a>

### Windows x64

1. [下载 Windows x64 便携包](https://github.com/yeqiu/Mjolnir/releases/download/windows-d4c74117f0a2/Mjolnir-1.0.0-windows-x64.zip)，将 ZIP **完整解压**到本地文件夹。
2. 双击 `mjolnir.exe` 启动。请保留同目录下的 DLL 和 `data` 文件夹，不要单独移动 EXE。

此包内置 Windows 版 ADB 和 Android 伴侣应用，已通过 GitHub Actions 构建和压缩包校验，尚未在 Windows 实机上验收。下载后可在 PowerShell 中运行 `Get-FileHash .\Mjolnir-1.0.0-windows-x64.zip -Algorithm SHA256`，与 [SHA-256 校验值](https://github.com/yeqiu/Mjolnir/releases/download/windows-d4c74117f0a2/Mjolnir-1.0.0-windows-x64.zip.sha256) 核对。

#### 从源码构建 Windows 版

在配置好 Flutter、Visual Studio「使用 C++ 的桌面开发」和 Windows SDK 的 Windows 电脑上，打开开发者模式，在项目根目录运行：

```powershell
flutter pub get
flutter run -d windows
# 或构建便携 ZIP：
.\tool\package_windows.ps1
```

打包脚本检查运行文件和 ADB，若 `build/releases/v<版本>+<构建号>/` 下有同版本的正式 Android APK，会将它一起放入 ZIP。

### macOS 安装步骤

1. 点击上方 **下载 macOS 安装包**，或直接下载 [`Mjolnir-1.0.0-macos-universal.dmg`](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-macos-universal.dmg)。
2. 打开 DMG，将 `Mjolnir.app` 拖入“应用程序”目录。
3. 首次启动时，如系统提示无法验证开发者，请先确认文件来源可信，再参考 Apple 的 [打开来自未识别开发者的 App](https://support.apple.com/zh-cn/102445) 说明。
4. 当前 macOS 构建使用临时签名（ad-hoc），尚未使用 Apple Developer ID 签名，也未经过 Apple 公证。请不要关闭 Gatekeeper。

### 校验安装包

下载后可在终端计算并核对 SHA-256，结果应与 [SHA256SUMS.txt](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/SHA256SUMS.txt) 中的值一致：

```bash
shasum -a 256 Mjolnir-1.0.0-macos-universal.dmg
```

### 安装 Android 伴侣应用

可以直接下载并安装 [`Mjolnir-1.0.0-android.apk`](https://github.com/yeqiu/Mjolnir/raw/refs/heads/main/build/releases/v1.0.0+1/Mjolnir-1.0.0-android.apk)，也可以将 APK 放到：

```text
~/Downloads/mjolnir/mobile/mjolnir.apk
```

之后在桌面端使用一键安装按钮安装到已连接的手机。

## 使用方法

### 1. 开启 USB 调试

在 Android 手机的“设置 → 关于手机”中连续点击版本号，开启开发者选项，然后进入“开发者选项”并启用“USB 调试”。

### 2. 连接设备

- **USB 连接：**使用数据线连接手机和 Mac，并在手机上允许 USB 调试授权。Mjolnir 会自动发现设备。
- **标准无线连接：**先通过 USB 连接，再点击设备卡片上的“切换无线”，应用会自动完成端口转发。
- **Android 11+ 无线调试：**在手机的“无线调试”页面选择“使用配对码配对设备”或扫码配对，然后在 Mjolnir 中点击“配对”或“扫码配对”。
- **手动连接：**点击顶部的“手动连接”，输入设备地址后直接连接。
- **历史设备：**曾经连接过的设备会被保存，可在历史记录中重新连接或彻底移除。

### 3. 管理设备

打开设备详情页后，可以查看设备信息、管理文件、浏览相册、使用 scrcpy 投屏，或执行截图、录屏、卸载应用、导出 APK 等快捷操作。

点击设备头像可以查看 Android 系统信息；右键头像可以设置设备昵称或自定义图标，也可以直接拖入图片完成裁剪。

### 4. 管理文件与媒体

左侧导航栏中的“文件管理”提供完整的 ADB 文件浏览和传输能力；“相册”按媒体类型和时间展示手机中的图片与视频。多选后可以批量复制到桌面端的 `fromAndroid` 目录。

## 常见问题

### 没有发现设备

检查数据线是否支持数据传输，确认手机已解锁且已接受 USB 调试授权。也可以在终端执行 `adb devices -l` 查看设备状态。

### Android 无线调试无法配对

确认手机系统为 Android 11 或更高版本，并确保 Mac 与手机处于同一局域网。优先使用系统的“无线调试 → 使用配对码配对设备”，然后在 Mjolnir 中输入配对信息。

### scrcpy 无法启动

在应用内重新检查 scrcpy 安装状态，确认已下载完整并通过校验。如果设备已连接但投屏失败，可以重新插拔数据线，或改用无线连接后重试。

### APK 安装失败

Mjolnir 会显示具体的安装失败原因。常见原因包括安装包签名冲突、CPU 架构不匹配、Android 版本不兼容或存储空间不足。

### macOS 提示无法打开应用

当前 DMG 尚未使用 Developer ID 签名和公证。请核对 SHA-256，确认安装包来自可信来源后，再按照 Apple 官方说明打开应用，不要全局关闭 Gatekeeper。

## 项目文档

- [需求记录](docs/需求记录.md)
- [参考项目与技术方案](docs/参考项目与技术方案.md)
- [测试报告](docs/测试报告.md)

## 本地开发

macOS 开发需要 Flutter SDK 和 Xcode。Windows 开发环境和构建命令见 [Windows x64](#windows-x64)。

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d macos
```

Android 应用 ID 和 macOS Bundle ID 均为 `com.yeqiu.mjolnir`。

### GitHub Actions 构建

仓库提供了一个触发脚本，会让 GitHub Actions **同时构建 macOS 和 Windows**，并可选构建 Android APK。脚本需要本机安装并登录 GitHub CLI：

```bash
# 构建 macOS + Windows，并创建 GitHub Release（默认不构建 APK）
./tool/build_github.sh --wait

# 同时构建 Android APK，并将 APK 放入 Release；Windows ZIP 也会内置该 APK
./tool/build_github.sh --apk --wait

# 只上传 Actions artifacts，不创建 GitHub Release
./tool/build_github.sh --no-release --wait
```

默认构建 `main` 分支。构建完成后，macOS DMG、Windows x64 便携 ZIP 和（可选的）Android APK 会作为同一 GitHub Release 的附件发布。

### 打包发布

在具备完整构建环境和签名文件的主机上执行：

```bash
flutter build apk --release
flutter build macos --release
python3 tool/package_release.py
```

打包脚本会核对版本号、签名和 Universal 架构，生成 DMG、APK 和校验文件，并输出到：

```text
build/releases/v<version>+<build>/
```

请妥善保管 Android 签名密钥和密码文件，不要将它们上传到公开仓库。

## 致谢

Mjolnir 使用 [Flutter](https://flutter.dev/) 构建，通过 [Android Debug Bridge](https://developer.android.com/tools/adb) 与设备通信，并支持由 [Genymobile/scrcpy](https://github.com/Genymobile/scrcpy) 提供的投屏能力。
