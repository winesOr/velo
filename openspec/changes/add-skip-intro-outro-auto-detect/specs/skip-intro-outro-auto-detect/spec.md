# Spec Delta

## Purpose

让 Android 手机经 HTTP 302 播放剧集时，通过当前播放的音频识别片头片尾，并支持只给指定剧集或视频设置兜底。

## ADDED Requirements

### Requirement: Per-series and per-item custom skip override

系统 SHALL 分别保存本剧和单视频的片头及片尾设置。单视频的明确设置优先于本剧。用户可将某一类型设为继承或关闭人工兜底。全局秒数默认关闭，启用后仅作为剧集的兜底。播放器 SHALL 提供可聚焦的本地设置和当前位置标记入口。

#### Scenario: Set a fallback for a single video

- **WHEN** 用户关闭全局兜底并只给当前视频设置片尾秒数
- **THEN** 该秒数只在当前视频中作为人工片尾标记，其他视频的片尾及本片的片头各自独立处理

#### Scenario: Disable inherited manual fallback

- **WHEN** 当前视频关闭片头人工兜底且本剧具有片头兜底
- **THEN** 当前视频跳过本剧及全局的片头人工兜底，仍处理可信的服务端或声学标记

### Requirement: Deterministic multi-source skip marker precedence

系统 SHALL 按片头和片尾分别选取唯一来源。优先级为服务端标记及章节规则、用户明确设置（单视频优先于本剧）、高置信度声学结果、AniSkip、低置信度声学或行为候选、全局秒数。低置信度候选仅提供手动跳过。现有章节覆盖规则适用于服务端标记的解析。

#### Scenario: Server intro and local fallback coexist

- **WHEN** 服务端只提供片头且本视频只配置了片尾兜底
- **THEN** 片头使用服务端区间，片尾使用本视频设置

#### Scenario: Detection arrives during countdown

- **WHEN** 低优先级标记的自动跳过尚未执行且当前播放位置收到有效的高优先级结果
- **THEN** 播放器重新校验当前位置并至多执行一次跳过，已跳过或已撤销的动作不得因刷新复发

### Requirement: Zero-traffic same-season behavior learning and quick marking

系统 SHALL 支持使用当前播放位置记录片头结束或片尾开始，并将明显的同季重复手动跳点作为候选。候选不得触发自动跳过。只有明确的用户操作参与行为学习。

#### Scenario: Repeated end-of-episode action

- **WHEN** 用户在同季连续两集的片尾以相近位置手动切集
- **THEN** Velo 可以提供片尾候选按钮，播放直链请求保持由正常播放决定

### Requirement: Manual AniSkip series binding

系统 SHALL 允许用户搜索并为当前剧季选择 MAL 条目。绑定 SHALL 覆盖该季的自动匹配及负缓存，并立即重新获取适用的当前集区间。

#### Scenario: Automatic title matching failed

- **WHEN** 当前剧季的自动匹配未命中，用户选择了对应的 AniSkip 条目
- **THEN** 当前集重新加载社区标记，按既定来源优先级合并

### Requirement: Zero-extra-traffic passive acoustic fingerprinting and online prefix matching

Android 手机的默认 mpv 播放会话 SHALL 只从当前解码器已处理的首尾音频生成指纹，检测不得请求其他媒体分段、阻塞起播或重开当前媒体。系统 SHALL 在本地为同季匹配积累至少两个不同集的有效样本。自动跳过需要当前片源的高置信匹配及该类型的自动跳过设置。新识别的片尾默认只显示按钮。

#### Scenario: Different cold opens

- **WHEN** 已有同季参考且第 3 集或之后的一集在不同时间进入相同片头
- **THEN** 使用当前集音频确认片头位置，以当前流的坐标给出跳过终点。在限定样片记录是否可于 5–8 秒内稳定识别

#### Scenario: Tail contains additional content

- **WHEN** 匹配到重复片尾音乐但后续内容尚无充分证据
- **THEN** 播放器展示可选跳过按钮，自动跳过片尾前应确认该动作不会越过已知的后续正片

### Requirement: Graceful degradation under passthrough and learning-phase fallback skip

系统 SHALL 在 PCM 不可用或采样不连续时维持正常播放和现有跳过来源。无效或已过期的音频与结果 MUST 与当前会话隔离。

#### Scenario: Manual fallback skips the learning window

- **WHEN** 全局、本剧或本视频的兜底先跳过了待学习的音频
- **THEN** 尊重该跳过，将缺失区间记录为样本不完整，允许后续播放补齐，不能推断该集无片头或无片尾

#### Scenario: Output bypasses PCM or source changes

- **WHEN** 播放走直通或其他不支持采集的输出，或同一会话切换剧集、片源或音轨
- **THEN** 暂停不可用的采集并丢弃旧代际结果，继续使用适用的已知标记与独立设置
