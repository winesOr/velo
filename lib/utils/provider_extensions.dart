import 'package:flutter/material.dart';
import '../media/ids.dart';
import 'package:provider/provider.dart';
import '../media/media_item.dart';
import '../media/media_library.dart';
import '../media/media_server_client.dart';
import '../services/plex_client.dart';
import '../i18n/strings.g.dart';
import '../providers/multi_server_provider.dart';
import '../providers/playback_state_provider.dart';

extension ProviderExtensions on BuildContext {
  PlexClient getPlexClientForServer(ServerId serverId) {
    final client = read<MultiServerProvider>().getPlexClientForServer(serverId);
    if (client == null) throw Exception(t.errors.noClientAvailable);
    return client;
  }

  PlexClient? tryGetPlexClientForServer(ServerId? serverId) {
    if (serverId == null) return null;
    final provider = Provider.of<MultiServerProvider?>(this, listen: false);
    return provider?.getPlexClientForServer(serverId);
  }

  PlexClient getPlexClientForLibrary(MediaLibrary library) {
    final serverId = serverIdOrNull(library.serverId);
    if (serverId == null) throw Exception(t.errors.noClientAvailable);
    return getPlexClientForServer(serverId);
  }

  PlexClient getPlexClientWithFallback(ServerId? serverId) {
    final provider = read<MultiServerProvider>();
    final client = _resolvePrioritized(serverId, provider.onlineServerIds, provider.getPlexClientForServer);
    if (client == null) throw Exception(t.errors.noClientAvailable);
    return client;
  }

  // ── Backend-neutral helpers ──────────────────────────────────────
  // These return [MediaServerClient] regardless of backend kind so callers
  // that consume only the [MediaServerClient] surface don't need to type-
  // check the result. Use [getPlexClientForServer] / [getPlexClientForLibrary]
  // when you specifically need a [PlexClient] (Plex-only flows like Live TV or
  // match/fix-match).

  MediaServerClient? tryGetMediaClientForServer(ServerId? serverId) {
    if (serverId == null) return null;
    final provider = Provider.of<MultiServerProvider?>(this, listen: false);
    final scope = read<PlaybackStateProvider?>()?.playbackAccountScope;
    if (scope != null) {
      final client = provider?.serverManager.getClientByScope(scope);
      return client?.serverId == serverId ? client : null;
    }
    return provider?.getClientForServer(serverId);
  }

  /// Get a [MediaServerClient] for the given serverId. Throws when the
  /// server isn't registered or is offline. Mirrors the throwing variant of
  /// the Plex-typed [getPlexClientForServer] helpers.
  MediaServerClient getMediaClientForServer(ServerId serverId) {
    final c = tryGetMediaClientForServer(serverId);
    if (c == null) throw Exception(t.errors.noClientAvailable);
    return c;
  }

  /// Re-resolve the owner after a confirmation dialog, before issuing a mutation.
  MediaServerClient getOnlineMediaClientForServer(ServerId? serverId) {
    final provider = read<MultiServerProvider>();
    if (serverId == null) throw Exception(t.errors.noClientAvailable);
    final scope = read<PlaybackStateProvider?>()?.playbackAccountScope;
    final online = scope == null
        ? provider.isServerOnline(serverId)
        : provider.serverManager.isClientOnline(serverId, clientScopeId: scope);
    if (!online) throw Exception(t.errors.noClientAvailable);
    return getMediaClientForServer(serverId);
  }

  MediaServerClient getMediaClientForLibrary(MediaLibrary library) {
    final serverId = serverIdOrNull(library.serverId);
    if (serverId == null) throw Exception(t.errors.noClientAvailable);
    return getMediaClientForServer(serverId);
  }

  /// Get a [MediaServerClient] for a [MediaItem], or null in offline mode /
  /// when the server isn't online.
  MediaServerClient? getMediaClientForItemOrNull(MediaItem item, {bool isOffline = false}) {
    if (isOffline) return null;
    return tryGetMediaClientForServer(serverIdOrNull(item.serverId));
  }

  /// Get a [MediaServerClient] for [serverId], falling back to the first
  /// online server only for an unqualified item. Throws if no client is available.
  MediaServerClient getMediaClientWithFallback(ServerId? serverId) {
    final c = tryGetMediaClientWithFallback(serverId);
    if (c == null) throw Exception(t.errors.noClientAvailable);
    return c;
  }

  /// Like [getMediaClientWithFallback] but returns null instead of throwing
  /// when no client is registered. Use this for non-critical surfaces (image
  /// loaders, list cards) that can render a fallback when the client isn't
  /// available — throwing during `build` would crash the widget instead.
  MediaServerClient? tryGetMediaClientWithFallback(ServerId? serverId) {
    final provider = Provider.of<MultiServerProvider?>(this, listen: false);
    if (provider == null) return null;
    final scope = read<PlaybackStateProvider?>()?.playbackAccountScope;
    if (scope != null) {
      final client = provider.serverManager.getClientByScope(scope);
      return serverId == null || client?.serverId == serverId ? client : null;
    }
    return _resolvePrioritized(serverId, provider.onlineServerIds, provider.getClientForServer);
  }
}

/// Resolve a qualified reference on its owner. Only unqualified references
/// may select an online server.
T? _resolvePrioritized<T>(String? preferred, Iterable<String> fallbacks, T? Function(ServerId) resolve) {
  if (preferred != null) {
    return resolve(ServerId(preferred));
  }
  for (final id in fallbacks) {
    final c = resolve(ServerId(id));
    if (c != null) return c;
  }
  return null;
}
