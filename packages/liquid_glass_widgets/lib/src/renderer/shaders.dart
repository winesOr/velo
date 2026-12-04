// ignore_for_file: public_member_api_docs

import 'dart:ui' as ui;

import '_env_web.dart' if (dart.library.io) '_env_io.dart';

const _shadersRoot = 'packages/liquid_glass_widgets/';

abstract class ShaderKeys {
  const ShaderKeys._();

  static const blendedGeometry =
      '${_shadersRoot}shaders/liquid_glass_geometry_blended.frag';

  static const liquidGlassRender =
      '${_shadersRoot}shaders/liquid_glass_final_render.frag';

  static Future<ui.FragmentProgram> loadProgram(String assetKey) async {
    try {
      return await ui.FragmentProgram.fromAsset(assetKey);
    } catch (error, stackTrace) {
      // When testing the package itself, its own assets are bundled without
      // the package prefix. App tests still use the production asset keys.
      if (isTestEnvironment && assetKey.startsWith(_shadersRoot)) {
        try {
          return await ui.FragmentProgram.fromAsset(
            assetKey.substring(_shadersRoot.length),
          );
        } catch (_) {
          // Preserve the original load error when neither key can be loaded.
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}
