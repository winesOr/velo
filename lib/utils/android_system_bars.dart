import 'dart:io';
import 'dart:ui' as ui;

import 'package:jni/jni.dart';

import 'app_logger.dart';

bool get isAndroid => Platform.isAndroid;
final _supportsInsetsController = JClass.forName(
  r'android/os/Build$VERSION',
).use((version) => version.staticFieldId('SDK_INT', 'I').get(version, jint.type) >= 30);
bool _reportedError = false;

/// AndroidX's window-backed controller sets legacy decor flags. Once a
/// Window has explicitly controlled its appearance, Android 12's ViewRootImpl
/// ignores these flags. Apply the same bits through the public API 30 setter.
Future<void> applyAppearance(int appearance, int mask) async {
  try {
    if (ui.isRunningOnPlatformThread) {
      _applyToCurrentWindow(appearance, mask);
    } else {
      await ui.runOnPlatformThread(() => _applyToCurrentWindow(appearance, mask));
    }
  } catch (error, stack) {
    if (!_reportedError) {
      _reportedError = true;
      appLogger.w('Could not apply Android system bar icon appearance', error: error, stackTrace: stack);
    }
  }
}

void _applyToCurrentWindow(int appearance, int mask) {
  if (!_supportsInsetsController) return;
  // Fetch the attached Activity each time. It can change across recreation.
  JObject.nullableType.fromReference(Jni.getCurrentActivity()).use((activity) {
    if (activity == null) return;
    _getObject(activity, 'getWindow', '()Landroid/view/Window;').use((window) {
      if (window == null) return;
      _getObject(window, 'getInsetsController', '()Landroid/view/WindowInsetsController;').use((controller) {
        if (controller == null) return;
        JClass.forName('android/view/WindowInsetsController').use((type) {
          type.instanceMethodId('setSystemBarsAppearance', '(II)V').call(controller, jvoid.type, [
            JValueInt(appearance),
            JValueInt(mask),
          ]);
        });
      });
    });
  });
}

JObject? _getObject(JObject target, String name, String signature) =>
    target.jClass.use((type) => type.instanceMethodId(name, signature).call(target, JObject.nullableType, []));
