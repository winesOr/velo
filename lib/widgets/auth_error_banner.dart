import 'package:flutter/material.dart';
import '../media/ids.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../connection/connection.dart';
import '../i18n/strings.g.dart';
import '../navigation/profile_navigation_scope.dart';
import '../profiles/profile.dart';
import '../profiles/active_profile_provider.dart';
import '../services/jellyfin_client.dart';
import '../screens/settings/add_jellyfin_screen.dart';
import '../providers/multi_server_provider.dart';
import '../screens/settings/add_connection_screen.dart';
import '../focus/focusable_button.dart';
import 'app_icon.dart';

/// Top-of-app banner for servers that answered and refused this account.
/// Distinct from "server offline" — the server is reachable, so empty hubs
/// need an explanation.
///
/// Two refusals, two rows. A rejected token (HTTP 401,
/// [MultiServerProvider.authErrorServers]) gets a CTA that opens
/// the exact MediaBrowser account or the Plex sign-in picker. The resulting
/// token replaces the stale row in the registry, which clears the auth-error
/// state on the next health sweep. A refused account (HTTP 403,
/// [MultiServerProvider.accessDeniedServers]) gets no CTA: a new sign-in gets
/// the same refusal, and only the server owner or the network the device is on
/// can change it.
///
/// Collapses to `SizedBox.shrink()` when no visible server refuses.
class AuthErrorBanner extends StatelessWidget {
  const AuthErrorBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final signInEntries = context.select<MultiServerProvider, List<({ServerId serverId, String displayName})>>(
      (p) => p.authErrorServers,
    );
    final deniedEntries = context.select<MultiServerProvider, List<({ServerId serverId, String displayName})>>(
      (p) => p.accessDeniedServers,
    );
    if (signInEntries.isEmpty && deniedEntries.isEmpty) return const SizedBox.shrink();

    final profiles = context.watch<ActiveProfileProvider?>();
    final profile = profiles?.active;
    final connections = <ServerId, JellyfinConnection>{};
    for (final entry in signInEntries) {
      final client = context.read<MultiServerProvider>().getClientForServer(entry.serverId);
      if (client is JellyfinClient) {
        connections[entry.serverId] = client.connection;
      } else if (profiles != null && profile != null) {
        for (final binding in profiles.connectionsByProfile[profile.id] ?? []) {
          final account = profiles.connectionsById[binding.connectionId];
          if (binding.isSelectedForServer &&
              account is JellyfinConnection &&
              account.serverMachineId == entry.serverId) {
            connections[entry.serverId] = account;
            break;
          }
        }
      }
    }
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in signInEntries)
              _BannerRow(
                icon: Symbols.lock_rounded,
                label: t.connections.sessionExpiredOne(
                  name: connections[entry.serverId]?.displayLabel ?? entry.displayName,
                ),
                action: FocusableButton(
                  onPressed: () => _openReauth(context, profile, connections[entry.serverId]),
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.onErrorContainer,
                      foregroundColor: scheme.errorContainer,
                    ),
                    onPressed: () => _openReauth(context, profile, connections[entry.serverId]),
                    child: Text(t.connections.signInAgain),
                  ),
                ),
              ),
            if (deniedEntries.isNotEmpty)
              _BannerRow(
                icon: Symbols.block_rounded,
                label: deniedEntries.length == 1
                    ? t.connections.accessDeniedOne(name: deniedEntries.first.displayName)
                    : t.connections.accessDeniedMany(count: deniedEntries.length),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openReauth(BuildContext context, Profile? profile, JellyfinConnection? account) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        settings: settingsSubpageRoute,
        builder: (_) => account != null
            ? AddJellyfinScreen(
                targetProfile: profile,
                dialect: account.dialect,
                knownServer: account,
                reauthConnectionId: account.id,
              )
            : const AddConnectionScreen(),
      ),
    );
  }
}

class _BannerRow extends StatelessWidget {
  const _BannerRow({required this.icon, required this.label, this.action});

  final IconData icon;
  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final action = this.action;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, action == null ? 16 : 8, 8),
      child: Row(
        children: [
          AppIcon(icon, fill: 1, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer, fontWeight: .w500),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 8), action],
        ],
      ),
    );
  }
}
