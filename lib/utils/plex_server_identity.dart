import 'package:xml/xml.dart';

import 'media_server_http_client.dart';

/// Checks the endpoint itself. A redirect to another server's identity
/// document does not establish who will receive credentials at the input URL.
bool plexResponseMatchesServer(MediaServerResponse response, String expectedMachineId) {
  if (expectedMachineId.isEmpty || response.statusCode != 200 || response.requestUri != response.effectiveUri) {
    return false;
  }
  final data = response.data;
  if (data is Map && data['MediaContainer'] is Map) {
    return (data['MediaContainer'] as Map)['machineIdentifier'] == expectedMachineId;
  }
  if (data is String) {
    final container = XmlDocument.parse(data).rootElement;
    return container.name.local == 'MediaContainer' && container.getAttribute('machineIdentifier') == expectedMachineId;
  }
  return false;
}

Future<bool> verifyPublicPlexIdentity(
  MediaServerHttpClient publicClient,
  String expectedMachineId, {
  required Duration timeout,
  AbortController? abort,
}) async {
  final response = await publicClient.get('/identity', timeout: timeout, abort: abort);
  return plexResponseMatchesServer(response, expectedMachineId);
}
