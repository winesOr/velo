import '../media/download_resolution.dart';
import '../media/media_item.dart';

/// Maps a per-item image path/URL to the actual downloadable URL.
/// Plex resolves paths through `getThumbnailUrl` (token-aware); Jellyfin
/// stores absolute URLs already and passes them through. Returning `null`
/// or an empty string skips the entry.
typedef ArtworkUrlResolver = String? Function(String path);

/// Stable storage key for artwork. Jellyfin image URLs carry `api_key` for
/// fetching, but persisted DB rows and hashed local filenames must not contain
/// long-lived tokens.
String artworkStorageKey(String pathOrUrl) {
  final queryStart = pathOrUrl.indexOf('?');
  if (queryStart < 0) return pathOrUrl;
  final fragment = pathOrUrl.indexOf('#');
  if (fragment >= 0 && fragment < queryStart) return pathOrUrl;
  final end = fragment < 0 ? pathOrUrl.length : fragment;
  final parts = pathOrUrl.substring(queryStart + 1, end).split('&');
  final safe = parts.where((part) {
    final equals = part.indexOf('=');
    final encodedKey = equals < 0 ? part : part.substring(0, equals);
    try {
      final key = Uri.decodeQueryComponent(encodedKey).toLowerCase();
      return key != 'api_key' && key != 'apikey' && !key.contains('token') && key != 'authorization';
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }).toList();
  if (safe.length == parts.length) return pathOrUrl;
  final query = safe.where((part) => part.isNotEmpty).join('&');
  return '${pathOrUrl.substring(0, queryStart)}${query.isEmpty ? '' : '?$query'}${pathOrUrl.substring(end)}';
}

/// Build [DownloadArtworkSpec]s for the four standard [MediaItem] image
/// fields (thumb, clearLogo, art, backgroundSquare). The four-field
/// enumeration is the same across backends; only the URL transformation
/// differs.
List<DownloadArtworkSpec> buildArtworkSpecs(MediaItem item, ArtworkUrlResolver resolveUrl) {
  final specs = <DownloadArtworkSpec>[];
  void addIfPresent(String? path) {
    if (path == null || path.isEmpty) return;
    final url = resolveUrl(path);
    if (url == null || url.isEmpty) return;
    specs.add(DownloadArtworkSpec(localKey: artworkStorageKey(path), url: url));
  }

  addIfPresent(item.thumbPath);
  addIfPresent(item.clearLogoPath);
  addIfPresent(item.artPath);
  addIfPresent(item.backgroundSquarePath);
  return specs;
}
