package com.edde746.plezy.exoplayer

import android.app.Activity
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class ExoPlayerCarrierSettingsTest {
  @Test
  fun settingsBounceAnActiveCarrierBeforePlatformAudioConfigArrives() {
    for (normalize in listOf(false, true)) {
      val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
      val core = ExoPlayerCore(activity)
      val factory = PlezyRenderersFactory(activity)
      val output = Proxy.newProxyInstance(AudioSink::class.java.classLoader, arrayOf(AudioSink::class.java)) { _, _, _ -> null } as AudioSink
      val carrier = IecCarrierSink(output, output, { true }, { false })
      val format = Format.Builder().setSampleMimeType(MimeTypes.AUDIO_TRUEHD).setChannelCount(6).setSampleRate(48_000).build()
      carrier.configure(AudioSink.AudioSinkConfig.Builder(format).build())
      factory::class.java.getDeclaredField("iecCarrierSink").apply { isAccessible = true }.set(factory, carrier)
      val player = ExoPlayer.Builder(activity).build()
      core::class.java.getDeclaredField("exoPlayer").apply { isAccessible = true }.set(core, player)
      core::class.java.getDeclaredField("renderersFactory").apply { isAccessible = true }.set(core, factory)
      try {
        core.setAudioPassthrough(true)
        if (normalize) core.setAudioNormalization(true) else core.setAudioPassthrough(false)
        val pending = core::class.java.getDeclaredField("pendingAudioRendererBounce").apply { isAccessible = true }.getBoolean(core)
        assertEquals(true, pending)
      } finally {
        core.dispose()
      }
    }
  }
}
