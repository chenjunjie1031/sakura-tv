# 樱花TV (SakuraTV) - 跨三端高清番剧客户端

基于 Flutter + `media_kit (libmpv)` 构建的 **Android / iOS / Windows** 三端原生适配番剧客户端，内置 60fps 实时 GPU 插帧、Anime4K v4.0 GLSL 超分着色器与端侧环回 HLS 智能预取代理。

## 核心特性

- **三端专属适配**
  - **Windows**：左侧 `NavigationRail` 导航、宽屏 4~6 列网格、左右分栏播放页、键鼠快捷键（`Space` / `←` / `→` / `↑` / `↓` / `F` / `Esc` / `N` / 滚轮音量）。
  - **Android**：Material 3 底部导航、Adaptive Icon、暗黑启动屏、全套触控手势与防误触锁屏。
  - **iOS**：`CupertinoPageRoute` 右滑返回、`BouncingScrollPhysics`、刘海/灵动岛 `SafeArea`、`AVAudioSession(.playback)` 静音开关有声、后台音频与 ProMotion 高刷支持。
- **B 站风格高性能播放器 (`libmpv`)**
  - 双击左侧快退 / 双击右侧快进（支持 5/10/15/30s 自定义步长与连续双击累加、半透明弧形涟漪反馈）；双击中间播放/暂停（桌面端切换全屏）。
  - 长按 2.0x 倍速、横向拖动精确 Seek、左侧亮度、右侧音量。
  - 实时 60 帧 GPU 平滑插帧（`oversample` / `mitchell`）+ 7 个官方 Anime4K v4.0 GLSL 着色器热切换。
  - 进度条 `ValueNotifier` 局部刷新 + `RepaintBoundary` 隔绝视频图层重绘 + 48MB 解复用缓冲 + `hr-seek=no` 秒跳关键帧 + 本地 HLS 代理下一分片后台预取。

## Codemagic 构建 iOS 未签名 IPA（自签安装）

本仓库已内置 [codemagic.yaml](codemagic.yaml) 与 [sakura_flutter/codemagic.yaml](sakura_flutter/codemagic.yaml)：

1. 登录 [Codemagic](https://codemagic.io/) 并关联本 GitHub 仓库（选择 **Flutter App (via codemagic.yaml)**）。
2. 选择工作流 **`SakuraTV iOS Unsigned IPA (Self-Sign Ready)`**，点击 **Start new build**。
3. 构建完成后在 **Artifacts** 下载 **`SakuraTV-unsigned.ipa`**，使用 TrollStore / AltStore / SideStore / Sideloadly / ESign / 爱思助手或个人证书自签安装。

## 本地构建

```bash
# Android APK
cd sakura_flutter
flutter build apk --release

# Windows Release（兼容中文父路径）
cd sakura_flutter
build_windows.bat
```
