import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart' show ClearPreferencesParameters;
import '../test_helpers/io_fakes.dart';
import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  tearDown(BaseSharedPreferencesService.resetForTesting);

  test('a failed save or reset retains the last durable value and notifier', () async {
    final backend = _FailingPreferences();
    SharedPreferencesAsyncPlatform.instance = backend;
    final service = await BaseSharedPreferencesService.initializeInstance(_TestPreferences.new);
    const pref = StringPref('selection');
    await service.write(pref, 'saved');
    final notifier = service.listenable(pref);
    backend.fail = true;
    await expectLater(service.write(pref, 'unsaved'), throwsStateError);
    await expectLater(service.reset(pref), throwsStateError);
    expect(service.read(pref), 'saved');
    expect(notifier.value, 'saved');
    backend.fail = false;
    await service.write(pref, 'retry');
    expect(notifier.value, 'retry');
  });

  test('an overlapping rejected save cannot publish over a successful one', () async {
    SharedPreferencesAsyncPlatform.instance = _FailingPreferences();
    final service = await BaseSharedPreferencesService.initializeInstance(_TestPreferences.new);
    const pref = StringPref('selection');
    final notifier = service.listenable(pref);
    final published = <String>[];
    notifier.addListener(() => published.add(notifier.value));
    final first = service.write(pref, 'saved');
    final failed = expectLater(service.write(pref, 'reject'), throwsStateError);
    await Future.wait([first, failed]);
    expect(published, ['saved']);
    expect(service.read(pref), 'saved');
  });

  group('a cache initialized before the widget clock starts', () {
    late _TestPreferences service;
    late _FailingPreferences backend;
    const pref = StringPref('selection');

    setUp(() async {
      backend = _FailingPreferences();
      SharedPreferencesAsyncPlatform.instance = backend;
      service = await BaseSharedPreferencesService.initializeInstance(_TestPreferences.new);
      await service.write(pref, 'initial');
    });

    testWidgets('an idle write and reset notify within the current pump', (tester) async {
      final notifier = service.listenable(pref);
      final published = <String>[];
      notifier.addListener(() => published.add(notifier.value));
      final write = service.write(pref, 'saved');
      await tester.pump();
      expect(published, ['saved']);
      await write;
      final reset = service.reset(pref);
      await tester.pump();
      expect(published, ['saved', '']);
      await reset;
    });

    testWidgets('a later pending write cannot delay or replace the committed notification', (tester) async {
      final notifier = service.listenable(pref);
      final published = <String>[];
      notifier.addListener(() => published.add(notifier.value));
      final write = service.write(pref, 'saved');
      final gate = backend.writeGate = Completer<void>();
      final rejected = expectLater(service.write(pref, 'delayed'), throwsStateError);
      expect(service.read(pref), 'delayed');
      await tester.pump();
      expect(published, ['saved']);
      await write;
      gate.completeError(StateError('disk full'));
      await rejected;
      expect(service.read(pref), 'saved');
      expect(published, ['saved']);
    });
  });

  test('failed shared cache load is coalesced but a later call retries', () async {
    final firstLoad = Completer<SharedPreferencesWithCache>();
    final originalError = StateError('preferences unavailable');
    final originalStackTrace = StackTrace.current;
    var loadCount = 0;

    BaseSharedPreferencesService.setCacheLoaderForTesting(() {
      loadCount++;
      if (loadCount == 1) return firstLoad.future;
      return SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions());
    });

    final firstCaller = BaseSharedPreferencesService.sharedCache();
    final concurrentCaller = BaseSharedPreferencesService.sharedCache();
    expect(identical(firstCaller, concurrentCaller), isTrue);
    expect(loadCount, 1);

    firstLoad.completeError(originalError, originalStackTrace);
    Object? caughtError;
    StackTrace? caughtStackTrace;
    try {
      await firstCaller;
    } catch (error, stackTrace) {
      caughtError = error;
      caughtStackTrace = stackTrace;
    }

    expect(identical(caughtError, originalError), isTrue);
    expect(caughtStackTrace.toString(), originalStackTrace.toString());

    final recovered = await BaseSharedPreferencesService.sharedCache();
    expect(loadCount, 2);
    await recovered.setBool('recovered', true);
    expect(recovered.getBool('recovered'), isTrue);
  });

  test('reset restores the production cache loader', () async {
    BaseSharedPreferencesService.setCacheLoaderForTesting(
      () => Future<SharedPreferencesWithCache>.error(StateError('injected failure')),
    );

    BaseSharedPreferencesService.resetForTesting();

    final cache = await BaseSharedPreferencesService.sharedCache();
    await cache.setString('loader', 'production');
    expect(cache.getString('loader'), 'production');
  });

  _poisonedCacheRegression();
}

/// A failed reopen after repair must reset the cached future so a later attempt
/// can retry instead of replaying the stale error (#1732).
void _poisonedCacheRegression() {
  group('repairCorruptStore', () {
    late Directory root;
    late PathProviderPlatform previousPathProvider;

    setUp(() async {
      resetSharedPreferencesForTest();
      root = await Directory.systemTemp.createTemp('plezy_repair_reopen_');
      previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProvider(root);
    });

    tearDown(() async {
      BaseSharedPreferencesService.resetForTesting();
      PathProviderPlatform.instance = previousPathProvider;
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('a reopen failure does not poison the shared cache', () async {
      final support = Directory(p.join(root.path, 'support'))..createSync(recursive: true);
      File(p.join(support.path, 'shared_preferences.json')).writeAsStringSync('{"theme":"dark"');

      var loadCount = 0;
      BaseSharedPreferencesService.setCacheLoaderForTesting(() {
        loadCount++;
        if (loadCount == 1) return Future<SharedPreferencesWithCache>.error(StateError('reopen failed'));
        return SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions());
      });

      await expectLater(BaseSharedPreferencesService.repairCorruptStore(), throwsA(isA<StateError>()));

      // The damaged file is already quarantined, so the next attempt has a
      // clean slate and must actually be allowed to use it.
      final recovered = await BaseSharedPreferencesService.sharedCache();
      expect(loadCount, 2);
      await recovered.setBool('recovered', true);
      expect(recovered.getBool('recovered'), isTrue);
    });
  });
}

class _TestPreferences extends BaseSharedPreferencesService {}

final class _FailingPreferences extends InMemorySharedPreferencesAsync {
  _FailingPreferences() : super.empty();

  bool fail = false;
  Completer<void>? writeGate;

  @override
  Future<bool> setString(String key, String value, SharedPreferencesOptions options) {
    if (value == 'delayed') {
      return writeGate!.future.then((_) => super.setString(key, value, options));
    }
    if (fail || value == 'reject') throw StateError('write failed');
    return super.setString(key, value, options);
  }

  @override
  Future<bool> clear(ClearPreferencesParameters parameters, SharedPreferencesOptions options) {
    if (fail) throw StateError('clear failed');
    return super.clear(parameters, options);
  }
}
