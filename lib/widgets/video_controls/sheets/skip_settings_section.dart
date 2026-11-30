import 'package:flutter/material.dart';

import '../../../danmaku/danmaku_session.dart';
import '../../../i18n/strings.g.dart';
import '../../../media/media_item.dart';
import '../../../media/skip_overrides.dart';
import '../../../mpv/mpv.dart';
import '../../../screens/settings/settings_utils.dart';
import '../../../services/aniskip_identity.dart';
import '../../../services/settings_service.dart';
import '../../../utils/dialogs.dart';
import '../../../utils/formatters.dart';
import '../../../utils/serial_future_queue.dart';
import '../../../utils/snackbar_helper.dart';
import '../../focusable_list_tile.dart';
import '../../settings_builder.dart';
import '../playback_extras_loader.dart';
import 'player_settings_controls.dart';

enum _SkipAction { inherit, disable, seconds, markStart, markEnd }

class SkipSettingsSection extends StatefulWidget {
  const SkipSettingsSection({super.key, required this.player, required this.metadata, this.danmakuSession});

  final Player player;
  final MediaItem metadata;
  final DanmakuSession? danmakuSession;

  @override
  State<SkipSettingsSection> createState() => _SkipSettingsSectionState();
}

class _SkipSettingsSectionState extends State<SkipSettingsSection> {
  static final _writes = SerialFutureQueue();
  bool _useSeries = true;

  @override
  Widget build(BuildContext context) => SettingsBuilder(
    prefs: const [SettingsService.skipOverrides, SettingsService.aniskipEnabled, SettingsService.aniskipBindings],
    builder: (context) {
      final strings = t.videoControls.skipSettings;
      final settings = SettingsService.instance;
      final metadata = widget.metadata;
      final series = metadata.seriesGlobalKey;
      final store = SkipOverridesStore.decode(settings.read(SettingsService.skipOverrides));
      final scoped =
          (_useSeries && series != null ? store.forSeries(series) : store.forItem(metadata.globalKey)) ??
          const ScopedSkipOverride();
      final season = seasonBehaviorScopeKey(metadata);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlayerDrawerHeading(strings.title),
          if (series != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: PlayerDrawerChoice(
                      label: strings.thisVideo,
                      selected: !_useSeries,
                      onTap: () => setState(() => _useSeries = false),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: PlayerDrawerChoice(
                      label: strings.thisSeries,
                      selected: _useSeries,
                      onTap: () => setState(() => _useSeries = true),
                    ),
                  ),
                ],
              ),
            ),
          for (final intro in [true, false])
            FocusableListTile(
              title: Text(intro ? strings.intro : strings.credits),
              subtitle: Text(_summary(intro ? scoped.intro : scoped.credits, intro: intro)),
              onTap: () => _perform(() => _edit(intro: intro, current: intro ? scoped.intro : scoped.credits)),
            ),
          if (series != null && season != null && settings.read(SettingsService.aniskipEnabled))
            FocusableListTile(
              title: Text(strings.bindAniSkip),
              subtitle: Text(_bindingLabel(settings, series, season)),
              onTap: () => _perform(() => _bindAniSkip(series, season)),
            ),
        ],
      );
    },
  );

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) showErrorSnackBar(context, t.videoControls.skipSettings.saveFailed);
    }
  }

  String _bindingLabel(SettingsService settings, String series, String season) {
    final id = AniSkipIdentityResolver.readBoundMalId(settings, seriesKey: series, seasonKey: season);
    return id == null ? t.videoControls.skipSettings.automaticMatch : t.videoControls.skipSettings.malId(id: id);
  }

  String _summary(SkipSegmentOverride segment, {required bool intro}) {
    final strings = t.videoControls.skipSettings;
    switch (segment.mode) {
      case SkipOverrideMode.inherit:
        return strings.inherit;
      case SkipOverrideMode.disabled:
        return strings.disabled;
      case SkipOverrideMode.custom:
        if (segment.seconds case final seconds?) return t.settings.secondsUnit(seconds: '$seconds');
        final start = _timestamp(segment.startMs ?? 0);
        final end = segment.endMs;
        if (intro && end == null) return strings.startPending(time: start);
        return strings.timeRange(start: start, end: end == null ? strings.endOfVideo : _timestamp(end));
    }
  }

  String _timestamp(int ms) => formatDurationTimestamp(Duration(milliseconds: ms));

  Future<void> _edit({required bool intro, required SkipSegmentOverride current}) async {
    final strings = t.videoControls.skipSettings;
    final item = widget.metadata.globalKey;
    final series = _useSeries ? widget.metadata.seriesGlobalKey : null;
    final position = widget.player.state.position.inMilliseconds;
    final duration = widget.player.state.duration.inMilliseconds;
    final hasPosition = position >= 0 && (duration <= 0 || position < duration);
    final start = current.startMs ?? 0;
    final end = current.endMs ?? (current.seconds == null ? null : current.seconds! * 1000);
    final title = intro ? strings.intro : strings.credits;
    final selected = await showOptionPickerDialog<_SkipAction>(
      context,
      title: title,
      options: [
        (icon: null, label: strings.inherit, value: _SkipAction.inherit),
        (icon: null, label: strings.disableFallback, value: _SkipAction.disable),
        (icon: null, label: strings.setSeconds, value: _SkipAction.seconds),
        if (hasPosition && (!intro || position > start))
          (
            icon: null,
            label: intro ? strings.markIntroEnd : strings.markCreditsStart,
            value: intro ? _SkipAction.markEnd : _SkipAction.markStart,
          ),
        if (intro && hasPosition && (end == null || position < end))
          (icon: null, label: strings.markIntroStart, value: _SkipAction.markStart),
      ],
    );
    if (!mounted || widget.metadata.globalKey != item || selected == null) return;

    Future<void> save(SkipSegmentOverride value) => _writes.run(() async {
      final settings = SettingsService.instance;
      final store = SkipOverridesStore.decode(settings.read(SettingsService.skipOverrides));
      final scoped = (series == null ? store.forItem(item) : store.forSeries(series)) ?? const ScopedSkipOverride();
      final changed = intro ? scoped.copyWith(intro: value) : scoped.copyWith(credits: value);
      final updated = series == null
          ? store.withItemOverride(item, changed)
          : store.withSeriesOverride(series, changed);
      await settings.write(SettingsService.skipOverrides, updated.encode());
    });

    if (selected == _SkipAction.seconds) {
      final maximum = duration > 0 ? (duration / 1000).ceil() : 3600;
      showNumericInputDialog(
        context: context,
        title: title,
        labelText: t.settings.secondsLabel,
        suffixText: t.settings.secondsShort,
        min: 1,
        max: maximum,
        currentValue: (current.seconds ?? 30).clamp(1, maximum),
        onSave: (seconds) => save(SkipSegmentOverride.seconds(seconds)),
      );
      return;
    }
    final value = switch (selected) {
      _SkipAction.inherit => const SkipSegmentOverride.inherit(),
      _SkipAction.disable => const SkipSegmentOverride.disabled(),
      _SkipAction.markStart => SkipSegmentOverride.range(startMs: position, endMs: intro ? end : null),
      _SkipAction.markEnd => SkipSegmentOverride.range(startMs: start, endMs: position),
      _SkipAction.seconds => throw StateError('Seconds require numeric input'),
    };
    await save(value);
  }

  Future<void> _bindAniSkip(String series, String season) async {
    final strings = t.videoControls.skipSettings;
    final settings = SettingsService.instance;
    final resolver = VideoControlsPlaybackExtrasLoader.aniskipResolver;
    final metadata = widget.metadata;
    final current = AniSkipIdentityResolver.readBoundMalId(settings, seriesKey: series, seasonKey: season);
    var query =
        VideoControlsPlaybackExtrasLoader.matchedAnimeTitle(metadata, widget.danmakuSession) ??
        stripSeasonSuffix(metadata.grandparentTitle ?? metadata.title ?? '');
    while (true) {
      if (!mounted || widget.metadata.globalKey != metadata.globalKey) return;
      final text = await showTextInputDialog(
        context,
        title: strings.bindAniSkip,
        labelText: t.common.search,
        initialValue: query,
        confirmText: t.common.search,
      );
      if (!mounted || widget.metadata.globalKey != metadata.globalKey || text == null) return;
      query = text;
      final candidates = await resolver.searchCandidates(query);
      if (!mounted || widget.metadata.globalKey != metadata.globalKey) return;
      final selected = await showOptionPickerDialog<int>(
        context,
        title: candidates.isEmpty ? strings.noMatches : strings.bindAniSkip,
        options: [
          for (final item in candidates)
            (
              icon: null,
              label: [item.title, ?item.year?.toString(), strings.malId(id: item.malId)].join(' · '),
              value: item.malId,
            ),
          (icon: null, label: strings.searchAgain, value: -1),
          if (current != null) (icon: null, label: strings.clearBinding, value: 0),
        ],
      );
      if (!mounted || widget.metadata.globalKey != metadata.globalKey || selected == null) return;
      if (selected == -1) continue;
      if (selected == 0) {
        final bindings = AniSkipBindings.decode(settings.read(SettingsService.aniskipBindings));
        await resolver.clearBinding(scopeKey: bindings.malIds.containsKey(season) ? season : series);
      } else {
        await resolver.bindSeries(scopeKey: season, malId: selected);
      }
      return;
    }
  }
}
