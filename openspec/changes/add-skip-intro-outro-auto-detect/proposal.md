# Proposal

## Why

Velo 已经消费 Plex、Jellyfin 和 Emby 的服务端标记，也能使用章节标题、AniSkip 和自定义秒数。自定义秒数当前是全局配置，无法只留给特定剧集或视频。在 Android 手机经 Emby HTTP 302 直链播放时，有些剧集缺少可信标记，服务端也可能读不到实际媒体。用户需要在正常播放中逐步识别这些剧集的片头片尾，避免为分析另外下载媒体。

## What Changes

- 增加本剧和仅此视频的片头、片尾兜底设置，以及从当前播放位置标记片头结束或片尾开始的入口。全局兜底继续默认关闭，启用时作用于剧集。TV 的共享入口保持遥控器焦点可达。
- 接入同季播放行为候选和 AniSkip 手动绑定，可用弹幕匹配得到的译名辅助搜索。用 Emby 实际响应核对现有 `Chapters[].MarkerType` 片尾路径。
- Android 首发验收以手机的默认 mpv 为准。客户端旁路读取正在解码的 PCM，在首尾窗口生成音频指纹，并在同季素材积累后于播放中匹配。识别在本地完成，不增加 302 媒体请求。沿用现有按钮、倒计时、撤销和时间轴。
- 用 Drift 保存有界的指纹、区间和同季参考。使用公开声学指纹设计，原生层负责提供音频数据并保留播放时序。ExoPlayer 的 PCM 路径可用于验证共用引擎，默认 mpv 的验收依赖 `mpv-build` 产物。

本变更范围为 Android 手机的声学识别和共用的跳过设置。Apple 原生集成、TV 声学识别与直通优化、公网 Go 服务处理、额外流请求及 VisionMPV 安装包代码均排除在本变更之外。

## Capabilities

### New Capabilities

- `skip-intro-outro-auto-detect` 提供按视频设置的回退时间、按类型的来源优先级及 Android 播放中的同季识别。

### Modified Capabilities

扩展现有 `resolveSkipMarkers()` 和 `VideoControlsPlaybackExtrasLoader` 的来源选择与更新。

## Impact

- 跳过设置及合并涉及 `lib/services/settings_service.dart`、`lib/services/aniskip_identity.dart`、`lib/media/skip_marker_resolver.dart`、`lib/widgets/video_controls/playback_extras_loader.dart`、`lib/widgets/video_controls/parts/playback_extras.dart` 和 `lib/widgets/video_controls/sheets/player_settings_drawer.dart`。
- 本地缓存涉及 `lib/database/app_database.dart` 和 `lib/database/tables.dart`。新增文案使用 `lib/i18n/*.i18n.json`，由 `scripts/codegen.sh` 生成 Dart。
- Android 的集成涉及 `PlezyRenderersFactory.kt`、`android/libmpv/` 与 Android mpv 播放桥。默认核心依赖 `edde746/mpv-build` 的补丁及 `mpv-build.lock.json` 关联的原生更新流程。
