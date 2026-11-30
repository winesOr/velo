package com.edde746.plezy.mpv

import com.edde746.plezy.shared.SkipAudioTapCollector
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MpvAudioTapBridgeTest {
  @Test
  fun nativeFramesKeepMediaTimeAcrossFormatChangesAndSeek() {
    val tap = SkipAudioTapCollector {}
    val pcm16 = ByteBuffer.allocateDirect(48000).order(ByteOrder.LITTLE_ENDIAN)
    val floatPcm = ByteBuffer.allocateDirect(96000).order(ByteOrder.LITTLE_ENDIAN)
    tap.setEnabled(true, 42)
    tap.consumeDecoded(pcm16, 48000, 1, false, 9_000_000, false)
    val initial = tap.drain().single()
    assertEquals(9000L, initial.mediaStartMs)
    assertEquals(42L, initial.serial)
    assertTrue(initial.discontinuity)

    tap.consumeDecoded(floatPcm, 48000, 1, true, 9_500_000, false)
    assertTrue(tap.drain().single().discontinuity)
    tap.consumeDecoded(floatPcm, 48000, 1, true, 10_000_000, false)
    tap.invalidate()
    assertTrue(tap.drain().isEmpty())
    tap.consumeDecoded(floatPcm, 48000, 1, true, 78_000_000, true)
    val afterSeek = tap.drain().single()
    assertEquals(78000L, afterSeek.mediaStartMs)
    assertTrue(afterSeek.discontinuity)
  }

  @Test
  fun callbacksAfterTeardownCannotDeliverAudio() {
    val tap = SkipAudioTapCollector {}
    val pcm = ByteBuffer.allocateDirect(48000)
    tap.setEnabled(true, 1)
    tap.consumeDecoded(pcm, 48000, 1, false, 0, false)
    tap.disable()
    tap.consumeDecoded(pcm, 48000, 1, false, 500_000, false)
    assertTrue(tap.drain().isEmpty())
  }
}
