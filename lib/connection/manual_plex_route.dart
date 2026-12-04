import '../exceptions/media_server_exceptions.dart';
import '../services/plex_auth_service.dart';
import '../utils/media_server_http_client.dart';
import '../utils/media_server_timeouts.dart';
import '../utils/plex_server_identity.dart';

/// A manually selected endpoint bypasses Plex discovery/latency ordering.
/// Fresh server objects still supply the active profile's scoped token.
class ManualPlexRoute extends PlexServer {
  final String selectedUrl;

  ManualPlexRoute(PlexServer server, this.selectedUrl)
    : super(
        name: server.name,
        clientIdentifier: server.clientIdentifier,
        accessToken: server.accessToken,
        connections: server.connections,
        owned: server.owned,
        product: server.product,
        platform: server.platform,
        lastSeenAt: server.lastSeenAt,
      );

  @override
  List<String> prioritizedEndpointUrls({String? preferredFirst}) => [selectedUrl];

  @override
  Stream<PlexConnection> findBestWorkingConnection({
    String? preferredUri,
    String? clientIdentifier,
    void Function(bool)? onTranscoderCapability,
  }) async* {
    final http = MediaServerHttpClient(baseUrl: selectedUrl, defaultHeaders: const {'Accept': 'application/json'});
    try {
      if (!await verifyPublicPlexIdentity(http, this.clientIdentifier, timeout: MediaServerTimeouts.plexProbe)) {
        throw const MediaServerUrlException('Plex route identity mismatch');
      }
      final authenticated = await http.get(
        '/',
        headers: {'X-Plex-Token': accessToken, 'X-Plex-Client-Identifier': ?clientIdentifier},
        timeout: MediaServerTimeouts.plexProbe,
      );
      throwIfHttpError(authenticated);
      if (!plexResponseMatchesServer(authenticated, this.clientIdentifier)) {
        throw const MediaServerUrlException('Plex route identity mismatch');
      }
    } finally {
      http.close();
    }
    final uri = Uri.parse(selectedUrl);
    yield PlexConnection(
      protocol: uri.scheme,
      address: uri.host,
      port: uri.port,
      uri: selectedUrl,
      local: false,
      relay: false,
      ipv6: uri.host.contains(':'),
    );
  }
}
