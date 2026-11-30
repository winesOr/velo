# Android mpv 音频采集补丁

补丁基于 Velo 锁定的 `edde746/mpv-build` 提交 `690a755f66c21240515bb2ef84f86a9187652856`，对应 mpv `v0.41.0`（`41f6a645068483470267271e1d09966ca3b9f413`）。它在 `player/audio.c` 的 `ao_process()` 读取完成裁剪的音频帧，此处保有媒体 PTS。AudioTrack 写入线程拿到的是用于输出的单调时钟时间。

## 回调约定

`mpv_android_set_audio_tap_callback` 在每个 mpv 核心注册一个可选回调，`cb = NULL` 时注销并等待正在执行的回调返回。注册使用独立互斥锁，回调应尽快返回，期间禁止再次调用 mpv。PCM 内存仅在当前回调有效。

回调给出交错布局的 S16 或 Float32、帧数、采样率、声道数、第一帧媒体时间（微秒）和断点标志。Android ABI 使用小端序。多声道平面 PCM 经有界暂存转成单声道 Float32。遇到无法映射媒体时间的变速、倒放、无时间戳或编码直通时丢弃该段并记录断点。Android 桥接将有效音频转换为 11,025 Hz 单声道，队列满时丢弃旧批次并标记断点。未导出此符号的旧库继续走已有的跳过标记和兜底。

## 本地构建

1. 在锁定的 `mpv-build` 提交中，将 `0133-player-android-pcm-audio-tap.patch` 放入 `patches/mpv/pool/`，并追加到 `patches/mpv/series.android`。按上游 Android 构建说明准备工具链。
2. 从 `mpv-build` 根目录依次运行 `bash platforms/android/download.sh`、`bash platforms/android/build.sh`、`bash platforms/android/package.sh`。仅构建 ARM64 时，给构建和打包脚本传入 `--arch arm64`。用 NDK 的 `llvm-nm -D` 检查实际打包的 `libmpv.so` 导出 `mpv_android_set_audio_tap_callback`。
3. 为 Velo 的四个 ABI 准备 `libmpv-android-local-<ABI>.tar.gz`。如果只构建了 ARM64，本地验证目录可用锁定的原始归档补齐其余 ABI，测试 APK 使用 ARM64。设置 `PLEZY_LOCAL_MPV_DIR` 指向该目录，从 Velo 根目录运行 `flutter build apk --debug --target-platform android-arm64`。
4. 用手机播放同季剧集，记录采集媒体时间、seek、切轨、暂停、退出和 302 请求对照。发布锁定值只指向有授权、可下载且已校验的资源。

补丁已对 mpv `v0.41.0` 加上现有 `0034` 音频修复的源码执行 `git apply --check`。JNI 构建使用仓库当前锁定的预编译库。带补丁的资源构建和手机播放仍待验证。
