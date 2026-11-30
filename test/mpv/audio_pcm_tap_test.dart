import 'dart:typed_data' show Int16List;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_audio_fingerprint.dart';
import 'package:plezy/mpv/models.dart';
import 'package:plezy/mpv/player/platform/player_android.dart';
import 'package:plezy/services/settings_service.dart';

import '../test_helpers/mock_player_channels.dart';
import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methodChannel = 'com.plezy/exo_player';
  const eventChannel = 'com.plezy/exo_player/events';

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  test('accepts only valid current-session PCM and shifts it onto the playback timeline', () async {
    final calls = <MethodCall>[];
    await withMockPlayerChannels(
      methodChannelName: methodChannel,
      eventChannelName: eventChannel,
      methodHandler: (call) async {
        calls.add(call);
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final player = PlayerAndroid();
        final chunks = <AudioPcmChunk>[];
        final subscription = player.streams.audioPcmTap.listen(chunks.add);
        Future<void> emit([Map<String, Object> changes = const {}]) async {
          final event = {
            'type': 'event',
            'name': 'audioPcm',
            'data': {
              'serial': 12,
              'mediaStartMs': 250,
              'sampleRateHz': 11025,
              'pcm': Uint8List.fromList([0x00, 0x80, 0xff, 0x7f]),
              'discontinuity': true,
              ...changes,
            },
          };
          await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
            eventChannel,
            const StandardMethodCodec().encodeSuccessEnvelope(event),
            (_) {},
          );
          await Future<void>.delayed(Duration.zero);
        }

        try {
          await emit();
          expect(chunks, isEmpty);
          await player.setAudioTapEnabled(true, serial: 12);
          expect(calls.where((call) => call.method == 'setAudioTapEnabled'), isEmpty);
          await player.open(Media('https://example.invalid/sample.mkv'), timelineOffset: const Duration(seconds: 5));
          final enable = calls.singleWhere((call) => call.method == 'setAudioTapEnabled');
          expect(enable.arguments, containsPair('instanceId', isA<int>()));
          expect(enable.arguments, containsPair('enabled', true));
          expect(enable.arguments, containsPair('serial', 12));
          await emit({'serial': 11});
          await emit({'mediaStartMs': -1});
          await emit({'sampleRateHz': 1000});
          await emit({'pcm': Uint8List(3)});
          await emit({'pcm': Uint8List(32770)});
          await emit({'pcm': Int16List(2)});
          expect(chunks, isEmpty);
          await emit();
          expect(chunks.single.mediaStartMs, 5250);
          expect(chunks.single.sampleRateHz, 11025);
          expect(chunks.single.samples, [-32768, 32767]);
          expect(chunks.single.discontinuity, isTrue);
          await player.setAudioTapEnabled(false, serial: 11);
          expect(calls.where((call) => call.method == 'setAudioTapEnabled'), hasLength(1));
          await player.setAudioTapEnabled(false, serial: 12);
          expect(calls.last.arguments, containsPair('enabled', false));
          await emit();
          expect(chunks, hasLength(1));
        } finally {
          await subscription.cancel();
          await player.dispose();
        }
      },
    );
  });

  test('missing native capture support does not interfere with playback', () async {
    await withMockPlayerChannels(
      methodChannelName: methodChannel,
      eventChannelName: eventChannel,
      methodHandler: (call) async {
        if (call.method == 'setAudioTapEnabled') throw MissingPluginException();
        return call.method == 'initialize' ? true : null;
      },
      testBody: () async {
        final player = PlayerAndroid();
        try {
          await player.setAudioTapEnabled(true, serial: 1);
          await player.open(Media('https://example.invalid/sample.mkv'));
          await player.setAudioTapEnabled(false, serial: 1);
        } finally {
          await player.dispose();
        }
      },
    );
  });
}
