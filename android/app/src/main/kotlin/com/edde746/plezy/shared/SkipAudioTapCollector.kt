package com.edde746.plezy.shared

import java.nio.ByteBuffer
import java.util.ArrayDeque
import kotlin.math.abs
import kotlin.math.roundToInt

internal data class PcmTapBatch(
  val serial: Long,
  val mediaStartMs: Long,
  val pcm: ByteArray,
  val discontinuity: Boolean
) {
  fun eventData(): Map<String, Any> = mapOf(
    "serial" to serial,
    "mediaStartMs" to mediaStartMs,
    "sampleRateHz" to SkipAudioTapCollector.SAMPLE_RATE,
    "discontinuity" to discontinuity,
    "pcm" to pcm
  )
}

/** Produces bounded batches without retaining or changing decoder buffers. */
internal class SkipAudioTapCollector(private val wakeConsumer: () -> Unit) {
  companion object {
    const val SAMPLE_RATE = 11025
    const val BATCH_SAMPLES = SAMPLE_RATE / 2
    const val MAX_BATCHES = 8
  }

  private data class Session(val serial: Long?)

  // Only session changes and the bounded handoff queue are shared. The sink
  // thread owns all format, timestamp and resampling state.
  private val lock = Any()

  @Volatile private var session = Session(null)
  private val batches = ArrayDeque<PcmTapBatch>()
  private var wakePending = false
  val enabled: Boolean get() = session.serial != null

  private var inputSession = session
  private var inputRate = 0
  private var channels = 0
  private var floatPcm = false
  private var previousBuffer: ByteBuffer? = null
  private var previousPts = Long.MIN_VALUE
  private var bufferStart = 0
  private var expectedUs = Long.MIN_VALUE
  private var samplePhase = 0
  private var sampleSum = 0.0
  private var sampleCount = 0
  private var sampleStartUs = 0L
  private var batchStartUs = 0L
  private var pcm = ByteArray(BATCH_SAMPLES * 2)
  private var batchSamples = 0
  private var gap = true

  fun setEnabled(enabled: Boolean, serial: Long) = synchronized(lock) {
    if (enabled || session.serial == serial) replaceSession(if (enabled) serial else null)
  }

  fun invalidate() = synchronized(lock) { replaceSession(session.serial) }

  fun disable() = synchronized(lock) { replaceSession(null) }

  private fun replaceSession(serial: Long?) {
    session = Session(serial)
    batches.clear()
  }

  fun drain(): List<PcmTapBatch> = synchronized(lock) {
    wakePending = false
    batches.toList().also { batches.clear() }
  }

  fun configure(rate: Int, channelCount: Int, isFloat: Boolean) {
    inputRate = if (rate in SAMPLE_RATE..192000 && channelCount in 1..32) rate else 0
    channels = channelCount
    floatPcm = isFloat
    discontinuity()
  }

  /** MPV supplies complete native frames whose storage expires with the callback. */
  fun consumeDecoded(buffer: ByteBuffer, rate: Int, channels: Int, isFloat: Boolean, ptsUs: Long, gap: Boolean) {
    if (!enabled) return
    if (inputRate != rate || this.channels != channels || floatPcm != isFloat) {
      configure(rate, channels, isFloat)
    } else if (gap) {
      discontinuity()
    }
    consume(buffer, buffer.position(), buffer.limit(), ptsUs, finished = true)
  }

  fun discontinuity() {
    previousBuffer = null
    expectedUs = Long.MIN_VALUE
    batchSamples = 0
    samplePhase = 0
    sampleSum = 0.0
    sampleCount = 0
    gap = true
  }

  fun consume(buffer: ByteBuffer, from: Int, to: Int, mediaTimeUs: Long, finished: Boolean) {
    val active = session
    val serial = active.serial ?: return
    if (inputRate == 0 || mediaTimeUs < 0) return
    if (inputSession !== active) {
      discontinuity()
      inputSession = active
    }
    if (previousBuffer !== buffer || previousPts != mediaTimeUs) {
      previousBuffer = buffer
      previousPts = mediaTimeUs
      bufferStart = from
    }
    if (finished) previousBuffer = null
    val sampleBytes = if (floatPcm) 4 else 2
    val frameBytes = sampleBytes * channels
    if (from == to) return
    if ((from - bufferStart) % frameBytes != 0 || (to - from) % frameBytes != 0) {
      discontinuity()
      return
    }
    val startUs = mediaTimeUs + (from - bufferStart) / frameBytes * 1_000_000L / inputRate
    if (expectedUs != Long.MIN_VALUE && abs(startUs - expectedUs) > 3000) {
      val start = bufferStart
      discontinuity()
      previousBuffer = if (finished) null else buffer
      previousPts = mediaTimeUs
      bufferStart = start
    }
    for (index in from until to step frameBytes) {
      val frameTimeUs = startUs + (index - from) / frameBytes * 1_000_000L / inputRate
      var mono = 0.0
      for (channel in 0 until channels) {
        val offset = index + channel * sampleBytes
        mono += if (floatPcm) {
          val bits = unsignedByte(buffer, offset) or
            (unsignedByte(buffer, offset + 1) shl 8) or
            (unsignedByte(buffer, offset + 2) shl 16) or
            (buffer.get(offset + 3).toInt() shl 24)
          val value = Float.fromBits(bits)
          if (value.isFinite()) value.coerceIn(-1f, 1f) * 32767.0 else 0.0
        } else {
          (unsignedByte(buffer, offset) or (buffer.get(offset + 1).toInt() shl 8)).toDouble()
        }
      }
      if (sampleCount == 0) sampleStartUs = frameTimeUs
      sampleSum += mono / channels
      sampleCount++
      samplePhase += SAMPLE_RATE
      if (samplePhase >= inputRate) {
        samplePhase -= inputRate
        if (batchSamples == 0) batchStartUs = sampleStartUs
        val sample = (sampleSum / sampleCount).roundToInt().coerceIn(-32768, 32767)
        pcm[batchSamples * 2] = sample.toByte()
        pcm[batchSamples * 2 + 1] = (sample shr 8).toByte()
        sampleSum = 0.0
        sampleCount = 0
        if (++batchSamples == BATCH_SAMPLES) {
          enqueue(active, PcmTapBatch(serial, batchStartUs / 1000, pcm, gap))
          pcm = ByteArray(BATCH_SAMPLES * 2)
          batchSamples = 0
          gap = false
        }
      }
    }
    expectedUs = startUs + (to - from) / frameBytes * 1_000_000L / inputRate
  }

  private fun unsignedByte(buffer: ByteBuffer, offset: Int): Int = buffer.get(offset).toInt() and 0xff

  private fun enqueue(active: Session, batch: PcmTapBatch) {
    val wake = synchronized(lock) {
      if (session !== active) return
      val overflow = batches.size == MAX_BATCHES
      if (overflow) batches.clear()
      batches.addLast(if (overflow) batch.copy(discontinuity = true) else batch)
      (!wakePending).also { wakePending = true }
    }
    if (wake) wakeConsumer()
  }
}
