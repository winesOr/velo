# Tasks

## 1. 按剧和单视频兜底

- [x] 1.1 在 `settings_service.dart` 与 `skip_marker_resolver.dart` 中接入本剧、单视频继承及显式关闭规则。全局默认 0，已启用的全局秒数仅作用于剧集。
- [x] 1.2 让首次装载与设置即时更新共用同一合并规则。在 `player_settings_drawer.dart` 提供作用域选择、清除及当前位置标记，使用 slang 文案和可聚焦控件。
- [x] 1.3 记录同季手动跳点作为按钮候选。回归检查候选等待手动确认、自动跳过撤销、单视频与本剧隔离，以及片头片尾各自的来源优先级。
- [ ] 1.4 AniSkip 手动绑定、负缓存失效、当前集刷新已接入，绑定及身份解析单测已通过。使用真实 Emby 响应复核 `CreditsStart`、片尾缺失及现有回退行为仍待联调。

## 2. 本地指纹和匹配引擎

- [x] 2.1 增加指纹、区间及同季参考的 Drift 存储，验证旧库迁移、作用域和清理。
- [x] 2.2 用合成和获准使用的音频样片验证重复段、不同冷开场、切音轨、短片头、重复配乐、片尾彩蛋及音频缺失。合成样片的 6 秒前缀命中，起止误差分别为 124 和 105 毫秒。真实剧集、彩蛋与设备耗时仍纳入真机验收。
- [x] 2.3 合并识别和已有标记，覆盖倒计时中的结果替换、窗口外晚到、撤销后刷新及切集代际隔离。候选只显示按钮，片尾自动跳过独立控制。

## 3. 验证 ExoPlayer PCM 旁路

- [x] 3.1 从 `PlezyRenderersFactory.kt` 的 PCM sink 读取已消耗的样本，以 Media3 流偏移及窗口位置换算媒体时间。5 项 Android JVM 测试覆盖采样、重试、队列溢出、跳转与会话隔离。Dart 通道和控件测试覆盖旧会话拒收、切换播放器和当前集确认。
- [ ] 3.2 用 Android 手机验证采集不会改写正常音频，记录变速、切轨、暂停及退出表现。此阶段验证共用指纹管线。（已在 `plezy_api36` ARM64 模拟器通过 `MpvAudioTapDeviceTest#exoPlayerCaptureUsesMediaTimeAfterRedirectAndSeek` 验证 302 播放与 seek 后媒体时间/断点；真机硬件音频与切轨仍待实机复核。）

## 4. 接入默认 Android mpv

- [x] 4.1 对照 mpv `v0.41.0` 源码确认 AudioTrack 写入端使用单调时钟。选用 `player/audio.c` 的 `ao_process()` 中带媒体 PTS 的裁剪后音频帧，补丁已在包含 `0034` 音频修复的源码上通过 `git apply --check`。
- [x] 4.2 接通可选 JNI 符号、共用有界采集队列及 ExoPlayer 回退路径。使用当前锁定库通过 `:libmpv:assembleDebug`、Android PCM JVM 测试及混淆规则检查。
- [ ] 4.3 构建带补丁的 Android 产物，确认导出符号和各 ABI 校验值。在手机验证实际采集、seek、变速、切轨、续播、直通、OpenSL ES 回退及多实例释放。发布产物通过验证后更新原生锁定链。（已本地构建 `arm64-v8a` 补丁包并通过 `llvm-nm -D` 确认导出 `T mpv_android_set_audio_tap_callback`，SHA-256 `450bc575d3332c0d97f08158adffd7c040f43dcb53b7319a53923588ca172cfa`；已在 `plezy_api36` ARM64 模拟器通过 Debug 4/4（含 302 采集、seek 断点、1.5x 变速过滤、1.0x 恢复及顺序释放）与 R8 混淆版 `MpvPlayerReachabilityTest` 1/1。其余 ABI 发布、真机直通/OpenSL ES 及更新锁定链仍待完成。）

## 5. 集成验证与真机验收

- [x] 5.1 提交快照通过生成文件检查、252 项 Flutter 回归、7 项 Android JVM 测试、原生格式检查和混淆规则检查。`flutter analyze` 有 10 条既有提示，无警告或错误。`:libmpv:assembleDebug` 使用当前锁定库，带采集补丁的 mpv `v0.41.0` 源码通过 `git apply --check`。完整 CI 仍报告翻译整理（含 25 个未使用键）、5 处图标规范问题、上述 analyzer 提示、7 处未使用声明和 4 个未使用文件。
- [ ] 5.2 用 Android 手机默认 mpv 经 Emby 302 播放同季至少三集，验证前两集建立参考、后续集用当前音频确认可变片头、片尾默认按钮以及不同视频的兜底互相隔离。
- [ ] 5.3 对照关闭与启用检测的相同播放操作，确认采集不新增媒体请求或打开其他集。记录起播时间、掉帧、音画同步、耗时及资源使用，说明所用 APK、设备、片源和音轨。（已在 `plezy_api36` ARM64 模拟器对照本地 HTTP 302 播放日志，关闭与启用采集请求完全一致：`[/play GET bytes=0-, /cdn/episode.wav GET bytes=0-, /play GET bytes=44-, /cdn/episode.wav GET bytes=44-]`；真机起播/掉帧/资源消耗仍待实机测量。）
- [ ] 5.4 验证已有兜底先跳过时保留设置且样本标记为不完整，验证跳过撤销、跨集刷新、既有标记来源、Watch Together 和共用 TV 控件焦点。
