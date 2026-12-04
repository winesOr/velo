package com.edde746.plezy.exoplayer

import android.util.Log
import androidx.media3.common.C
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.SeekPoint
import androidx.media3.extractor.TrackAwareSeekMap
import androidx.media3.extractor.TrackOutput
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Extractor wrapper that repairs seeking for MKV files media3 reports as unseekable.
 *
 * Two repairs, in priority order:
 * - [SeekMap.Unseekable] with a known duration (no Cues element at all): replaced with a
 *   proportional byte-position estimate, resynced to the nearest Cluster boundary after seeking.
 * - A [TrackAwareSeekMap] whose [SeekMap.isSeekable] is false (media3 1.11.0 builds the Matroska
 *   seek map while parsing Cues, which for files whose Tracks element follows the Clusters is
 *   before any track is known — the primary seek track stays unset even though the Cues parsed):
 *   wrapped so seeks resolve through the per-track cue lookups using the track IDs observed on
 *   this output.
 */
@androidx.media3.common.util.UnstableApi
class CuelessSeekExtractorWrapper(
  private val delegate: Extractor
) : Extractor {

  companion object {
    private const val TAG = "CuelessSeek"

    // MKV Cluster element ID: 0x1F43B675 (4-byte EBML Class-D ID)
    private val CLUSTER_ID = byteArrayOf(0x1F, 0x43, 0xB6.toByte(), 0x75)
    private const val SCAN_BUFFER_SIZE = 8192

    // Cluster ID + up to eight size bytes + first child ID.
    private const val HEADER_OVERLAP = 12
    private const val BACKWARD_WINDOW = 1024L * 1024L
  }

  private var inputLength: Long = C.LENGTH_UNSET.toLong()
  private var scanStart = 0L
  private var previousWindowEnd: Long? = null
  private var lastClusterInWindow: Long? = null
  private val scanBuffer = ByteArray(SCAN_BUFFER_SIZE + HEADER_OVERLAP)
  private var carry = 0
  private var isApproximateSeeking = false
  private var pendingSeekTimeUs: Long = C.TIME_UNSET

  /** Track IDs and types observed on the output, consulted by [TrackCueSeekMap]. */
  private val registeredTracks = CopyOnWriteArrayList<Pair<Int, Int>>()

  override fun sniff(input: ExtractorInput): Boolean = delegate.sniff(input)

  override fun init(output: ExtractorOutput) {
    delegate.init(SeekInterceptingOutput(output))
  }

  override fun read(input: ExtractorInput, seekPosition: PositionHolder): Int {
    if (inputLength == C.LENGTH_UNSET.toLong()) {
      inputLength = input.length
    }
    if (pendingSeekTimeUs != C.TIME_UNSET) {
      return scanForCluster(input, seekPosition)
    }
    return delegate.read(input, seekPosition)
  }

  override fun seek(position: Long, timeUs: Long) {
    pendingSeekTimeUs = if (isApproximateSeeking && position > 0) timeUs else C.TIME_UNSET
    scanStart = position
    previousWindowEnd = null
    lastClusterInWindow = null
    carry = 0
    if (pendingSeekTimeUs == C.TIME_UNSET) delegate.seek(position, timeUs)
  }

  override fun release() = delegate.release()

  /** Scan one chunk per read so the loader can cancel even inside a very large Cluster. */
  private fun scanForCluster(input: ExtractorInput, seekPosition: PositionHolder): Int {
    val windowEnd = previousWindowEnd
    val readLimit = if (windowEnd == null) {
      SCAN_BUFFER_SIZE
    } else {
      (windowEnd - input.position + HEADER_OVERLAP).coerceIn(0, SCAN_BUFFER_SIZE.toLong()).toInt()
    }
    val start = input.position - carry
    val count = if (readLimit > 0) input.read(scanBuffer, carry, readLimit) else C.RESULT_END_OF_INPUT
    if (count == C.RESULT_END_OF_INPUT) {
      lastClusterInWindow?.let { return finishClusterSeek(it, seekPosition) }
      if (scanStart == 0L) {
        pendingSeekTimeUs = C.TIME_UNSET
        return Extractor.RESULT_END_OF_INPUT
      }
      // An estimate inside the final Cluster has no following boundary. Search earlier windows
      // for the closest preceding Cluster without feeding a file-start seek to the decoder.
      previousWindowEnd = scanStart
      scanStart = (scanStart - BACKWARD_WINDOW).coerceAtLeast(0)
      seekPosition.position = scanStart
      carry = 0
      return Extractor.RESULT_SEEK
    }
    val end = carry + count
    for (i in 0..end - 6) {
      val position = start + i
      if (windowEnd != null && position >= windowEnd) break
      if (isClusterHeader(i, end, position)) {
        if (windowEnd == null) return finishClusterSeek(position, seekPosition)
        lastClusterInWindow = position
      }
    }
    carry = minOf(HEADER_OVERLAP, end)
    scanBuffer.copyInto(scanBuffer, 0, end - carry, end)
    return Extractor.RESULT_CONTINUE
  }

  private fun isClusterHeader(offset: Int, end: Int, position: Long): Boolean {
    for (i in CLUSTER_ID.indices) if (scanBuffer[offset + i] != CLUSTER_ID[i]) return false
    val first = scanBuffer[offset + 4].toInt() and 0xff
    if (first == 0) return false
    val sizeBytes = Integer.numberOfLeadingZeros(first) - 23
    val child = offset + 4 + sizeBytes
    if (child >= end) return false
    var size = (first and (0xff ushr sizeBytes)).toLong()
    for (i in offset + 5 until child) size = (size shl 8) or (scanBuffer[i].toLong() and 0xff)
    val unknownSize = (1L shl (sizeBytes * 7)) - 1
    if (size == 0L || (size != unknownSize && inputLength >= 0 && size > inputLength - position - 4 - sizeBytes)) return false
    // Timestamp, CRC-32, Void, Position, PrevSize, SilentTracks, blocks or EncryptedBlock.
    return when (scanBuffer[child].toInt() and 0xff) {
      0xE7, 0xBF, 0xEC, 0xA7, 0xAB, 0x58, 0xA3, 0xA0, 0xAF -> true
      else -> false
    }
  }

  private fun finishClusterSeek(position: Long, seekPosition: PositionHolder): Int {
    seekPosition.position = position
    delegate.seek(position, pendingSeekTimeUs)
    pendingSeekTimeUs = C.TIME_UNSET
    return Extractor.RESULT_SEEK
  }

  /**
   * ExtractorOutput wrapper that intercepts [seekMap] calls to replace
   * [SeekMap.Unseekable] with an approximate proportional SeekMap.
   */
  private inner class SeekInterceptingOutput(
    private val delegate: ExtractorOutput
  ) : ExtractorOutput {

    override fun track(id: Int, type: Int): TrackOutput {
      if (registeredTracks.none { it.first == id }) {
        registeredTracks.add(id to type)
      }
      return delegate.track(id, type)
    }

    override fun endTracks() = delegate.endTracks()

    override fun seekMap(seekMap: SeekMap) {
      if (seekMap is SeekMap.Unseekable) {
        val durationUs = seekMap.durationUs
        if (durationUs != C.TIME_UNSET && durationUs > 0) {
          Log.i(TAG, "Replacing Unseekable with approximate SeekMap (duration=${durationUs / 1_000_000}s)")
          isApproximateSeeking = true
          delegate.seekMap(ApproximateSeekMap(durationUs))
          return
        }
      } else if (!seekMap.isSeekable && seekMap is TrackAwareSeekMap) {
        Log.i(TAG, "Wrapping unseekable TrackAwareSeekMap with per-track cue seeking")
        isApproximateSeeking = false
        delegate.seekMap(TrackCueSeekMap(seekMap))
        return
      }
      // File has real Cues or unknown duration — pass through
      isApproximateSeeking = false
      delegate.seekMap(seekMap)
    }
  }

  /**
   * Approximate SeekMap that estimates byte positions proportionally.
   * Used when the MKV has no Cues but has a known duration.
   */
  private inner class ApproximateSeekMap(
    private val durationUs: Long
  ) : SeekMap {

    override fun isSeekable(): Boolean = true

    override fun getDurationUs(): Long = durationUs

    override fun getSeekPoints(timeUs: Long): SeekMap.SeekPoints {
      val length = inputLength
      if (length == C.LENGTH_UNSET.toLong() || durationUs <= 0) {
        return SeekMap.SeekPoints(SeekPoint(0, 0))
      }
      val clampedTimeUs = timeUs.coerceIn(0, durationUs)
      val position = (clampedTimeUs.toDouble() / durationUs * length).toLong().coerceIn(0, length)
      return SeekMap.SeekPoints(SeekPoint(clampedTimeUs, position))
    }
  }

  /**
   * Routes seeks through [TrackAwareSeekMap]'s per-track cue lookups when the delegate reports
   * unseekable overall. The per-track queries read the live cue data (populated once the Cues
   * element parsed), so they resolve correctly even when the map was constructed before the
   * Tracks element — the media3 1.11.0 tracks-after-clusters case (androidx/media #3377).
   */
  private inner class TrackCueSeekMap(
    private val delegate: TrackAwareSeekMap
  ) : SeekMap {

    override fun isSeekable(): Boolean = delegate.isSeekable || seekableTrackId() != null

    override fun getDurationUs(): Long = delegate.durationUs

    override fun getSeekPoints(timeUs: Long): SeekMap.SeekPoints {
      if (delegate.isSeekable) return delegate.getSeekPoints(timeUs)
      val trackId = seekableTrackId() ?: return delegate.getSeekPoints(timeUs)
      return delegate.getSeekPoints(timeUs, trackId)
    }

    /** Mirrors media3's primary-track priority: video first, then audio, then anything with cues. */
    private fun seekableTrackId(): Int? {
      var audio: Int? = null
      var fallback: Int? = null
      for ((id, type) in registeredTracks) {
        if (!delegate.isSeekable(id)) continue
        when (type) {
          C.TRACK_TYPE_VIDEO -> return id
          C.TRACK_TYPE_AUDIO -> if (audio == null) audio = id
          else -> if (fallback == null) fallback = id
        }
      }
      return audio ?: fallback
    }
  }
}
