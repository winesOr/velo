import 'dart:async';

import 'package:flutter/services.dart';

/// Mirrors the icon brightness chosen by Flutter's composited overlay regions
/// and explicit SystemChrome requests, including routes outside Settings.
class SystemBarMessenger extends BinaryMessenger {
  SystemBarMessenger(this._delegate, this._apply);

  final BinaryMessenger _delegate;
  final Future<void> Function(int appearance, int mask) _apply;
  static const _lightStatusBar = 8;
  static const _lightNavigationBar = 16;
  int _appearance = 0;
  int _mask = 0;
  int _revision = 0;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final reply = _delegate.send(channel, message);
    if (channel != SystemChannels.platform.name || message == null) return reply;
    final call = SystemChannels.platform.codec.decodeMethodCall(message);
    if (call.method != 'SystemChrome.setSystemUIOverlayStyle') return reply;
    final args = call.arguments as Map;
    final previous = (_appearance, _mask);
    _update(args['statusBarIconBrightness'], _lightStatusBar);
    _update(args['systemNavigationBarIconBrightness'], _lightNavigationBar);
    if ((_appearance, _mask) == previous) return reply;

    // Wait for Flutter's native PlatformPlugin to finish its legacy flag
    // update. A later request may already have changed the desired appearance.
    final revision = ++_revision;
    return reply?.then((data) async {
      if (revision == _revision) await _apply(_appearance, _mask);
      return data;
    });
  }

  void _update(Object? brightness, int bit) {
    if (brightness == null) return;
    _mask |= bit;
    if (brightness == Brightness.dark.toString()) {
      _appearance |= bit;
    } else {
      _appearance &= ~bit;
    }
  }

  void restoreAppearance() {
    if (_mask != 0) unawaited(_apply(_appearance, _mask));
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _delegate.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _delegate.handlePlatformMessage(channel, data, callback);
}
