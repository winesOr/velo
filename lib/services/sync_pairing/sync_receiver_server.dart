import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../../utils/app_logger.dart';
import '../../utils/serial_future_queue.dart';
import 'sync_import_service.dart';
import 'sync_pairing_protocol.dart';
import 'sync_pairing_session.dart';

/// TV-side listener for a single phone-to-TV sync handoff.
class SyncReceiverServer {
  SyncReceiverServer({
    required this.importer,
    this.port = syncPairingDefaultPort,
    this.lifetime = const Duration(minutes: 5),
    Future<List<String>> Function()? lanAddresses,
    Future<HttpServer> Function(int port)? bind,
    Future<KeyPair> Function()? newKeyPair,
  }) : _addresses = lanAddresses ?? _lanAddresses,
       _bind = bind ?? ((port) => HttpServer.bind(InternetAddress.anyIPv4, port)),
       _newKeyPair = newKeyPair ?? SyncPairingCrypto.newKeyPair;

  final Future<List<String>> Function() _addresses;
  final Future<HttpServer> Function(int) _bind;
  final Future<KeyPair> Function() _newKeyPair;
  final SyncImportService importer;
  final int port;
  final Duration lifetime;

  HttpServer? _server;
  SyncPairingSession? _session;
  String? _hostId;
  KeyPair? _keyPair;
  String? _publicKey;
  String? _localAddress;
  int _actualPort = 0;
  final _lifecycle = SerialFutureQueue();
  int _generation = 0;
  bool _disposed = false;
  Future<SyncReceiverState>? _startFuture;
  final _stateController = StreamController<SyncReceiverState>.broadcast();
  Timer? _expiryTimer;
  bool _imported = false;

  Stream<SyncReceiverState> get states => _stateController.stream;

  SyncReceiverState get state =>
      SyncReceiverState(pairing: pairing, localAddress: _localAddress, publicKey: _publicKey, imported: _imported);

  SyncPairingUri? get pairing {
    final session = _session;
    final host = _localAddress;
    final publicKey = _publicKey;
    final hostId = _hostId;
    if (session == null ||
        session.isExpired() ||
        session.isClaimed ||
        session.isExhausted ||
        host == null ||
        publicKey == null ||
        hostId == null) {
      return null;
    }
    return SyncPairingUri(host: host, port: _actualPort, publicKey: publicKey, token: session.token, hostId: hostId);
  }

  String? get hostId => _hostId;

  Future<SyncReceiverState> start() {
    if (_disposed) return Future.error(StateError('Sync receiver is disposed'));
    final generation = _generation;
    return _startFuture ??= _lifecycle.run(() async {
      try {
        if (generation == _generation) await _start(generation);
        return state;
      } catch (_) {
        if (generation != _generation) return state;
        _startFuture = null;
        rethrow;
      }
    });
  }

  Future<void> _start(int generation) async {
    final addresses = await _addresses();
    if (generation != _generation) return;
    if (addresses.isEmpty) throw const SocketException('No LAN IPv4 address available');
    final localAddress = addresses.first;
    final server = await _bind(port);
    KeyPair? keyPair;
    try {
      if (generation != _generation) return;
      keyPair = await _newKeyPair();
      if (generation != _generation) return;
      final publicKey = await SyncPairingCrypto.publicKeyBase64(keyPair);
      if (generation != _generation) return;
      final session = SyncPairingSession(
        token: SyncPairingSession.generateToken(),
        expiresAt: DateTime.now().add(lifetime),
      );
      final hostId = _newHostId();
      server.listen(
        _handleRequest,
        onError: (Object error) => appLogger.w('SyncReceiver: listener error', error: error),
      );
      _session = session;
      _hostId = hostId;
      _keyPair = keyPair;
      _publicKey = publicKey;
      _localAddress = localAddress;
      _actualPort = server.port;
      _expiryTimer = Timer(lifetime, _expire);
      _server = server;
      _emit();
      appLogger.i('SyncReceiver: listening on http://$localAddress:${server.port}');
    } finally {
      // Only a committed start transfers ownership of these resources.
      if (!identical(server, _server)) {
        keyPair?.destroy();
        await server.close(force: true);
      }
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    var headersCommitted = false;
    try {
      if (request.method != 'POST' || request.uri.path != '/v1/sync') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final session = _session;
      final hostId = _hostId;
      final receiverKeyPair = _keyPair;
      if (session == null || hostId == null || receiverKeyPair == null || session.isExpired() || session.isClaimed) {
        response.statusCode = HttpStatus.gone;
        await response.close();
        return;
      }
      final auth = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
      final token = auth.startsWith('Bearer ') ? auth.substring(7) : '';
      if (!session.acceptToken(token)) {
        response.statusCode = session.isExhausted ? HttpStatus.tooManyRequests : HttpStatus.unauthorized;
        await response.close();
        _emit();
        return;
      }
      try {
        final body = await utf8.decoder.bind(request).join();
        if (body.length > 8 * 1024 * 1024) {
          response.statusCode = HttpStatus.requestEntityTooLarge;
          await response.close();
          return;
        }
        final decoded = jsonDecode(body);
        if (decoded is! Map) throw const FormatException('Invalid sync envelope');
        final envelope = SyncEnvelope.fromJson(Map<String, dynamic>.from(decoded));
        if (envelope.hostId != hostId) throw const FormatException('Wrong sync host');
        final requestKey = await SyncPairingCrypto.deriveKey(
          localKeyPair: receiverKeyPair,
          remotePublicKey: envelope.publicKey,
          token: session.token,
          hostId: hostId,
          direction: 'phone-to-tv',
        );
        final payload = await SyncPairingCrypto.open(key: requestKey, envelope: envelope);
        if (payload.hostId.isNotEmpty && payload.hostId != hostId) {
          throw const FormatException('Payload host mismatch');
        }
        if (!identical(session, _session)) throw const FormatException('Sync session ended');
        await importer.apply(payload);
        if (!identical(session, _session)) throw const FormatException('Sync session ended');

        final responseKey = await SyncPairingCrypto.deriveKey(
          localKeyPair: receiverKeyPair,
          remotePublicKey: envelope.publicKey,
          token: session.token,
          hostId: hostId,
          direction: 'tv-to-phone',
        );
        final ack = await SyncPairingCrypto.sealAck(
          key: responseKey,
          hostId: hostId,
          publicKey: _publicKey!,
          request: envelope,
        );
        response.statusCode = HttpStatus.ok;
        headersCommitted = true;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(ack.toJson()));
        await response.close();
        // Notify the UI only after the phone has the authenticated ACK. The
        // receive screen intentionally stays mounted so the claimed token can
        // still answer a replay with 410 instead of closing the listener.
        if (!identical(session, _session)) return;
        _imported = true;
        _expiryTimer?.cancel();
        _emit();
      } catch (error) {
        // A claimed token gets exactly one authenticated attempt. If the
        // ciphertext or payload is bad, never let the same QR be retried.
        if (identical(session, _session)) {
          _imported = false;
          _emit();
        }
        if (!headersCommitted) {
          response.statusCode = HttpStatus.badRequest;
          await response.close();
        } else {
          await response.close();
        }
        rethrow;
      }
    } catch (error, stackTrace) {
      appLogger.w('SyncReceiver: failed to import payload', error: error, stackTrace: stackTrace);
      try {
        if (!headersCommitted) response.statusCode = HttpStatus.badRequest;
        await response.close();
      } catch (_) {}
    }
  }

  void _expire() {
    _emit();
  }

  void _emit() {
    if (!_disposed) _stateController.add(state);
  }

  Future<void> stop() {
    _generation++;
    _startFuture = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final server = _server;
    _server = null;
    _session = null;
    _hostId = null;
    _keyPair?.destroy();
    _keyPair = null;
    _publicKey = null;
    _localAddress = null;
    _actualPort = 0;
    _imported = false;
    _emit();
    return _lifecycle.run(() async {
      await server?.close(force: true);
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _stateController.close();
  }

  static Future<List<String>> _lanAddresses() async {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    final addresses = <String>[];
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.isLoopback || address.isLinkLocal) continue;
        if (!addresses.contains(address.address)) addresses.add(address.address);
      }
    }
    return addresses;
  }

  static String _newHostId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}

class SyncReceiverState {
  const SyncReceiverState({
    required this.pairing,
    required this.localAddress,
    required this.publicKey,
    required this.imported,
  });

  final SyncPairingUri? pairing;
  final String? localAddress;
  final String? publicKey;
  final bool imported;

  bool get ready => pairing != null;
}
