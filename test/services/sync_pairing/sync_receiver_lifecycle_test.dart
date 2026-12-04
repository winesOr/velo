import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/sync_pairing/sync_import_service.dart';
import 'package:plezy/services/sync_pairing/sync_pairing_protocol.dart';
import 'package:plezy/services/sync_pairing/sync_receiver_server.dart';

class _UnusedImport extends Fake implements SyncImportService {}

void main() {
  test('stop drains a pending bind before the next start reuses the port', () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    var binds = 0;
    var port = 0;
    final receiver = SyncReceiverServer(
      importer: _UnusedImport(),
      lanAddresses: () async => ['127.0.0.1'],
      bind: (_) async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        port = server.port;
        if (++binds == 1) {
          entered.complete();
          await gate.future;
        }
        return server;
      },
    );
    addTearDown(receiver.dispose);
    final first = receiver.start();
    final coalesced = receiver.start();
    await entered.future;
    final stopping = receiver.stop();
    final replacement = receiver.start();
    gate.complete();
    expect((await first).ready, isFalse);
    expect((await coalesced).ready, isFalse);
    await stopping;
    expect((await replacement).pairing?.port, port);
    expect(binds, 2);
  });

  test('dispose waits for an outstanding key, destroys it and releases the real TCP socket', () async {
    final generating = Completer<void>();
    final key = Completer<KeyPair>();
    var boundPort = 0;
    final receiver = SyncReceiverServer(
      importer: _UnusedImport(),
      lanAddresses: () async => ['127.0.0.1'],
      bind: (_) async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        boundPort = server.port;
        return server;
      },
      newKeyPair: () {
        generating.complete();
        return key.future;
      },
    );
    final states = <SyncReceiverState>[];
    final stream = receiver.states.listen(states.add);
    addTearDown(stream.cancel);
    final start = receiver.start();
    await generating.future;
    var finished = false;
    final disposal = receiver.dispose().then((_) => finished = true);
    final pair = await SyncPairingCrypto.newKeyPair();
    expect(finished, isFalse);
    key.complete(pair);
    expect((await start).ready, isFalse);
    await disposal;
    expect(pair.hasBeenDestroyed, isTrue);
    expect(states.any((state) => state.ready), isFalse);
    expect(receiver.pairing, isNull);
    await expectLater(receiver.start(), throwsStateError);
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, boundPort);
    await probe.close(force: true);
  });
}
