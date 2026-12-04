import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/utils/system_bar_messenger.dart';

void main() {
  final delegate = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const platform = SystemChannels.platform;
  final requests = <String>[];
  final updates = <(int, int)>[];
  late SystemBarMessenger messenger;

  setUp(() {
    requests.clear();
    updates.clear();
    delegate.setMockMethodCallHandler(platform, (call) async {
      requests.add(call.method);
      return 'platform reply';
    });
    messenger = SystemBarMessenger(delegate, (appearance, mask) async => updates.add((appearance, mask)));
  });
  tearDown(() => delegate.setMockMethodCallHandler(platform, null));

  Future<dynamic> send(String method, [Object? args]) async {
    final message = platform.codec.encodeMethodCall(MethodCall(method, args));
    final reply = await messenger.send(platform.name, message);
    return platform.codec.decodeEnvelope(reply!);
  }

  test('mirrors the requested icons, retaining omitted flags and restoring on resume', () async {
    const style = 'SystemChrome.setSystemUIOverlayStyle';
    messenger.restoreAppearance();
    expect(updates, isEmpty);

    expect(await send(style, {'statusBarIconBrightness': 'Brightness.dark'}), 'platform reply');
    expect(updates, [(8, 8)]);
    await send(style, {'statusBarIconBrightness': null, 'systemNavigationBarIconBrightness': 'Brightness.dark'});
    await send(style, {'statusBarIconBrightness': 'Brightness.light'});
    await send(style, {'statusBarColor': 0, 'statusBarIconBrightness': 'Brightness.light'});
    expect(updates, [(8, 8), (24, 24), (16, 24)]);
    messenger.restoreAppearance();
    expect(updates.last, (16, 24));
    expect(updates, hasLength(4));
    expect(requests, [style, style, style, style]);
  });

  test('a newer style supersedes an in-flight request', () async {
    const style = 'SystemChrome.setSystemUIOverlayStyle';
    await Future.wait([
      send(style, {'statusBarIconBrightness': 'Brightness.dark'}),
      send(style, {'statusBarIconBrightness': 'Brightness.light'}),
    ]);
    expect(requests, [style, style]);
    expect(updates, [(0, 8)]);
  });

  test('forwards an unrelated binary channel without decoding its payload', () async {
    final request = ByteData(1)..setUint8(0, 255);
    final response = ByteData(1)..setUint8(0, 123);
    delegate.setMockMessageHandler('other/binary', (bytes) async {
      expect(bytes, same(request));
      return response;
    });
    addTearDown(() => delegate.setMockMessageHandler('other/binary', null));
    expect(await messenger.send('other/binary', request), same(response));
    expect(updates, isEmpty);
  });

  test('other SystemChrome calls receive the original reply without changing icon appearance', () async {
    expect(await send('SystemChrome.setEnabledSystemUIMode', 'SystemUiMode.edgeToEdge'), 'platform reply');
    expect(requests.single, 'SystemChrome.setEnabledSystemUIMode');
    expect(updates, isEmpty);
  });
}
