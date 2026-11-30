package com.edde746.plezy.exoplayer

import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SkipAudioTapCollectorTest {
  @Test
  fun disabledCaptureLeavesDecoderBufferIntact() {
    val tap = SkipAudioTapCollector { error("Disabled capture must not wake the consumer") }
    tap.configure(48000, 2, false)
    val buffer = stereo(24000)
    val original = buffer.array().copyOf()
    tap.consume(buffer, 0, buffer.limit(), 0, true)
    assertTrue(tap.drain().isEmpty())
    assertEquals(0, buffer.position())
    assertEquals(original.size, buffer.limit())
    assertTrue(original.contentEquals(buffer.array()))
  }

  @Test
  fun stereoPcmSurvivesPartialDrainsAndBufferByteOrder() {
    val tap = SkipAudioTapCollector {}
    tap.setEnabled(true, 9)
    tap.configure(48000, 2, false)
    val buffer = stereo(48000)
    val split = 12101 * 4
    tap.consume(buffer, 0, split, 1_250_000, false)
    tap.consume(buffer, split, split, 1_250_000, false)
    tap.consume(buffer, split, buffer.limit(), 1_250_000, true)
    val batches = tap.drain()
    assertEquals(listOf(1250L, 1749L), batches.map { it.mediaStartMs })
    assertEquals(listOf(true, false), batches.map { it.discontinuity })
    for (batch in batches) {
      assertEquals(9L, batch.serial)
      assertEquals(SkipAudioTapCollector.BATCH_SAMPLES * 2, batch.pcm.size)
      assertTrue(batch.pcm.asList().chunked(2).all { it == listOf((-28).toByte(), (-1).toByte()) })
    }
    assertEquals(ByteOrder.BIG_ENDIAN, buffer.order())
    assertEquals(0, buffer.position())
  }

  @Test
  fun floatPcmUsesTheSameMediaTimeAndMonoEncoding() {
    val tap = SkipAudioTapCollector {}
    tap.setEnabled(true, 4)
    tap.configure(48000, 2, true)
    val buffer = ByteBuffer.allocate(24000 * 8).order(ByteOrder.LITTLE_ENDIAN)
    repeat(24000) { buffer.putFloat(-0.75f).putFloat(0.25f) }
    buffer.flip()
    buffer.order(ByteOrder.BIG_ENDIAN)
    tap.consume(buffer, 0, buffer.limit(), 3_000_000, true)
    val batch = tap.drain().single()
    assertEquals(3000L, batch.mediaStartMs)
    val samples = ByteBuffer.wrap(batch.pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
    assertTrue((0 until samples.limit()).all { samples.get(it).toInt() == -8192 })
  }

  @Test
  fun overflowSignalsGapAndPostsOnlyOneWakeUntilDrain() {
    var wakes = 0
    val tap = SkipAudioTapCollector { wakes++ }
    tap.configure(48000, 2, false)
    tap.setEnabled(true, 2)
    val buffer = stereo(24000)
    repeat(SkipAudioTapCollector.MAX_BATCHES + 2) { index ->
      tap.consume(buffer, 0, buffer.limit(), index * 500_000L, true)
    }
    assertEquals(1, wakes)
    val retained = tap.drain()
    assertEquals(2, retained.size)
    assertTrue(retained.first().discontinuity)
    assertFalse(retained.last().discontinuity)
    assertEquals(3999L, retained.first().mediaStartMs)
  }

  @Test
  fun invalidationFormatAndSerialChangesDiscardStaleSamples() {
    val tap = SkipAudioTapCollector {}
    val buffer = stereo(24000)
    fun consume(pts: Long) = tap.consume(buffer, 0, buffer.limit(), pts, true)
    tap.configure(48000, 2, false)
    tap.setEnabled(true, 1)
    consume(0)
    tap.invalidate()
    assertTrue(tap.drain().isEmpty())
    consume(17_000_000)
    val afterSeek = tap.drain().single()
    assertTrue(afterSeek.discontinuity)
    assertEquals(17000L, afterSeek.mediaStartMs)
    consume(17_500_000)
    tap.setEnabled(true, 2)
    tap.setEnabled(false, 1)
    assertTrue(tap.drain().isEmpty())
    tap.discontinuity()
    consume(4_000_000)
    assertEquals(2L, tap.drain().single().serial)
    tap.configure(0, 2, false)
    consume(5_000_000)
    tap.configure(48000, 0, false)
    consume(5_500_000)
    assertTrue(tap.drain().isEmpty())
    tap.configure(48000, 2, false)
    consume(6_000_000)
    tap.disable()
    consume(6_500_000)
    assertFalse(tap.enabled)
    assertTrue(tap.drain().isEmpty())
  }

  private fun stereo(frames: Int): ByteBuffer {
    val pcm = ByteBuffer.allocate(frames * 4).order(ByteOrder.LITTLE_ENDIAN)
    repeat(frames) { pcm.putShort(-1000).putShort(944) }
    pcm.flip()
    return pcm.order(ByteOrder.BIG_ENDIAN)
  }
}
