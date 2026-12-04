import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../screens/settings/settings_utils.dart';
import '../navigation/profile_navigation_scope.dart';
import '../services/settings_service.dart';
import '../services/settings_mutation_service.dart';
import '../theme/settings_presentation.dart';
import '../utils/snackbar_helper.dart';
import '../utils/selection_feedback.dart';
import 'app_icon.dart';
import 'focusable_list_tile.dart';
import 'settings_section.dart';
import 'settings_icon.dart';

/// Reactive setting tiles bound to a [Pref] via [SettingsService.listenable].
/// Eliminates the field-mirror + setState + manual reload pattern that used to
/// surround every settings row.

/// Shared commit path for every tile: persist [value] under [pref], then hand
/// it to the tile's optional [onAfterWrite] callback.
///
/// `onChanged` returns a future nobody awaits, so a declining effect has to be
/// reported here — thrown past this point it becomes an unhandled async error.
Future<void> _writeAndNotify<T>(
  BuildContext context,
  Pref<T> pref,
  T value,
  FutureOr<void> Function(T)? onAfterWrite, {
  bool feedback = true,
}) async {
  if (feedback && !const DeepCollectionEquality().equals(SettingsService.instance.read(pref), value)) {
    selectionFeedback();
  }
  final failure = await const SettingsMutationService().write(context, pref, value);
  if (failure != null && context.mounted) showErrorSnackBar(context, failure.display);
  if (onAfterWrite != null) await onAfterWrite(value);
}

/// Apply the extra breathing room only where a setting has explanatory copy.
Widget _withDescriptionStyle(BuildContext context, Widget tile) => ListTileTheme.merge(
  minVerticalPadding: 12,
  subtitleTextStyle: SettingsPresentation.rowDescription(context),
  child: tile,
);

/// Shared scaffold for the tiles that render a tappable settings row: same
/// leading icon, title style and row density everywhere. [trailing] defaults
/// to the chevron used by every row that opens a dialog.
class _SettingRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? subtitle;
  final Widget? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final FocusNode? focusNode;

  const _SettingRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.value,
    this.trailing,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 350 || MediaQuery.textScalerOf(context).scale(SettingsPresentation.rowFontSize) > 20;
        final valueText = value == null
            ? null
            : DefaultTextStyle(style: SettingsPresentation.value(context), child: value!);
        final details = stacked && valueText != null
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [?subtitle, valueText])
            : subtitle;
        final tile = FocusableListTile(
          focusNode: focusNode,
          leading: SettingsIcon(icon),
          title: !stacked && valueText != null
              ? Row(
                  spacing: 8,
                  children: [
                    Expanded(child: Text(title)),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: constraints.maxWidth * .36),
                      child: valueText,
                    ),
                  ],
                )
              : Text(title),
          subtitle: details == null ? null : Padding(padding: const EdgeInsets.only(top: 4), child: details),
          trailing: IconTheme.merge(
            data: IconThemeData(size: 13, color: SettingsPresentation.muted(context)),
            child: trailing ?? const AppIcon(Symbols.chevron_right_rounded),
          ),
          onTap: onTap,
          enabled: onTap != null,
        );
        return subtitle == null ? tile : _withDescriptionStyle(context, tile);
      },
    );
  }
}

/// SwitchListTile bound to a [Pref<bool>].
class SettingSwitchTile extends StatelessWidget {
  final Pref<bool> pref;
  final IconData icon;
  final String title;
  final String? subtitle;
  final FutureOr<void> Function(bool)? onAfterWrite;
  final bool enabled;
  final FocusNode? focusNode;

  const SettingSwitchTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onAfterWrite,
    this.enabled = true,
    this.focusNode,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (context, value, _) {
        final tile = FocusableSwitchListTile(
          focusNode: focusNode,
          secondary: SettingsIcon(icon),
          title: Text(title),
          subtitle: subtitle == null ? null : Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle!)),
          value: value,
          // The switch tile owns feedback, including its whole-row activation.
          onChanged: enabled ? (v) => _writeAndNotify(context, pref, v, onAfterWrite, feedback: false) : null,
        );
        return subtitle == null ? tile : _withDescriptionStyle(context, tile);
      },
    );
  }
}

/// Standard settings row that navigates to another screen.
class SettingNavigationTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final WidgetBuilder? destinationBuilder;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final IconData trailingIcon;
  final bool enabled;

  const SettingNavigationTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.destinationBuilder,
    this.onTap,
    this.focusNode,
    this.trailingIcon = Symbols.chevron_right_rounded,
    this.enabled = true,
  }) : assert(destinationBuilder != null || onTap != null || !enabled);

  @override
  Widget build(BuildContext context) {
    return _SettingRow(
      focusNode: focusNode,
      icon: icon,
      title: title,
      subtitle: subtitle != null ? Text(subtitle!) : null,
      value: value != null ? Text(value!) : null,
      trailing: AppIcon(trailingIcon),
      onTap: enabled
          ? (onTap ??
                () => Navigator.push(
                  context,
                  MaterialPageRoute(settings: settingsSubpageRoute, builder: destinationBuilder!),
                ))
          : null,
    );
  }
}

/// ListTile that opens [showNumericInputDialog] and writes back.
class SettingNumberTile extends StatelessWidget {
  final Pref<int> pref;
  final IconData icon;
  final String title;

  /// Short current value displayed beside the title.
  final String Function(int) subtitleBuilder;
  final String? subtitle;
  final String Function(int)? descriptionBuilder;
  final String labelText;
  final String suffixText;
  final FutureOr<void> Function(int)? onAfterWrite;

  const SettingNumberTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    required this.subtitleBuilder,
    this.subtitle,
    this.descriptionBuilder,
    required this.labelText,
    required this.suffixText,
    this.onAfterWrite,
  }) : assert(subtitle == null || descriptionBuilder == null);

  @override
  Widget build(BuildContext context) {
    final bounds = SettingsService.numericBounds(pref);
    if (bounds == null) throw StateError('A numeric setting must declare its bounds');
    return ValueListenableBuilder<int>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (_, value, _) => _SettingRow(
        icon: icon,
        title: title,
        subtitle: switch (descriptionBuilder?.call(value) ?? subtitle) {
          final description? => Text(description),
          null => null,
        },
        value: Text(subtitleBuilder(value)),
        onTap: () => showNumericInputDialog(
          context: context,
          title: title,
          labelText: labelText,
          suffixText: suffixText,
          min: bounds.$1.toInt(),
          max: bounds.$2.toInt(),
          currentValue: value,
          onSave: (v) => _writeAndNotify(context, pref, v, onAfterWrite),
        ),
      ),
    );
  }
}

/// ListTile that opens [showSelectionDialog] and writes the chosen value.
class SettingSelectionTile<T> extends StatelessWidget {
  final Pref<T> pref;
  final IconData icon;
  final String title;

  /// Short current value displayed beside the title.
  final String Function(T) subtitleBuilder;
  final String? subtitle;
  final String Function(T)? descriptionBuilder;
  final List<DialogOption<T>> options;
  final FutureOr<void> Function(T)? onAfterWrite;

  const SettingSelectionTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    required this.subtitleBuilder,
    this.subtitle,
    this.descriptionBuilder,
    required this.options,
    this.onAfterWrite,
  }) : assert(subtitle == null || descriptionBuilder == null);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<T>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (_, value, _) => _SettingRow(
        icon: icon,
        title: title,
        subtitle: switch (descriptionBuilder?.call(value) ?? subtitle) {
          final description? => Text(description),
          null => null,
        },
        value: Text(subtitleBuilder(value)),
        onTap: () async {
          final picked = await showSelectionDialog<T>(
            context: context,
            title: title,
            options: options,
            currentValue: value,
          );
          // Null = dismissed; a picked option's value may itself be null
          // (nullable prefs use a "same as default" option).
          if (picked == null) return;
          if (context.mounted) await _writeAndNotify(context, pref, picked.value, onAfterWrite);
        },
      ),
    );
  }
}

/// ListTile that opens [showChecklistDialog] for a pref holding the
/// *unchecked* option values, so an option added later starts checked. The
/// subtitle lists the checked options, then [description].
class SettingChecklistTile extends StatelessWidget {
  final Pref<List<String>> uncheckedPref;
  final IconData icon;
  final String title;
  final String description;
  final List<DialogOption<String>> options;

  /// Options that are always checked and cannot be unchecked.
  final Set<String> locked;

  const SettingChecklistTile({
    super.key,
    required this.uncheckedPref,
    required this.icon,
    required this.title,
    required this.description,
    required this.options,
    this.locked = const {},
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<String>>(
      valueListenable: SettingsService.instance.listenable(uncheckedPref),
      builder: (_, unchecked, _) {
        final checked = [
          for (final option in options)
            if (locked.contains(option.value) || !unchecked.contains(option.value)) option,
        ];
        return _SettingRow(
          icon: icon,
          title: title,
          subtitle: Text('${checked.map((option) => option.title).join(', ')} · $description'),
          onTap: () => showChecklistDialog<String>(
            context: context,
            title: title,
            options: options,
            checked: {for (final option in checked) option.value},
            locked: locked,
            onSave: (values) => _writeAndNotify(context, uncheckedPref, [
              for (final option in options)
                if (!values.contains(option.value)) option.value,
            ], null),
          ),
        );
      },
    );
  }
}

/// ListTile that opens [showRegexInputDialog] for a [Pref<String>].
class SettingRegexTile extends StatelessWidget {
  final Pref<String> pref;
  final IconData icon;
  final String title;
  final String subtitle;
  final String defaultValue;
  final FutureOr<void> Function(String)? onAfterWrite;

  const SettingRegexTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.defaultValue,
    this.onAfterWrite,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (_, value, _) => _SettingRow(
        icon: icon,
        title: title,
        subtitle: Text(subtitle),
        onTap: () => showRegexInputDialog(
          context: context,
          title: title,
          currentValue: value,
          defaultValue: defaultValue,
          onSave: (v) => _writeAndNotify(context, pref, v, onAfterWrite),
        ),
      ),
    );
  }
}

/// SegmentedSetting bound to a [Pref<T>].
class SettingSegmentedTile<T> extends StatelessWidget {
  final Pref<T> pref;
  final IconData icon;
  final String title;
  final List<ButtonSegment<T>> segments;
  final FutureOr<void> Function(T)? onAfterWrite;

  const SettingSegmentedTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    required this.segments,
    this.onAfterWrite,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<T>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (_, value, _) => SegmentedSetting<T>(
        icon: icon,
        title: title,
        segments: segments,
        selected: value,
        // The segmented control owns its single feedback pulse.
        onChanged: (v) => _writeAndNotify(context, pref, v, onAfterWrite, feedback: false),
      ),
    );
  }
}

/// ListTile that opens [showColorInputDialog] for a hex-string [Pref].
/// Trailing widget is a small color swatch.
class SettingColorTile extends StatelessWidget {
  final Pref<String> pref;
  final IconData icon;
  final String title;
  final String? subtitle;
  final FutureOr<void> Function(String hex)? onAfterWrite;

  const SettingColorTile({
    super.key,
    required this.pref,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onAfterWrite,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: SettingsService.instance.listenable(pref),
      builder: (_, hex, _) => _SettingRow(
        icon: icon,
        title: title,
        subtitle: subtitle != null ? Text(subtitle!) : null,
        trailing: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: hexToColor(hex),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          ),
        ),
        onTap: () => showColorInputDialog(
          context: context,
          title: title,
          currentHex: hex,
          onSave: (v) => _writeAndNotify(context, pref, v, onAfterWrite),
        ),
      ),
    );
  }
}
