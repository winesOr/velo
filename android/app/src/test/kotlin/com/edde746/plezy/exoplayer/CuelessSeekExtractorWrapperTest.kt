package com.edde746.plezy.exoplayer

import androidx.media3.common.C
import androidx.media3.common.DataReader
import androidx.media3.extractor.DefaultExtractorInput
import androidx.media3.extractor.Extractor
import androidx.media3.extractor.ExtractorInput
import androidx.media3.extractor.ExtractorOutput
import androidx.media3.extractor.PositionHolder
import androidx.media3.extractor.SeekMap
import androidx.media3.extractor.TrackOutput
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CuelessSeekExtractorWrapperTest {
  private val cluster = byteArrayOf(0x1F, 0x43, 0xB6.toByte(), 0x75, 0x83.toByte(), 0xE7.toByte(), 0x81.toByte(), 0)
  private val boundary = 1 + 2 * 1024 * 1024 - 2

  @Test
  fun findsSplitHeaderPastLargeBlockAndSkipsFalseId() {
    assertEquals(boundary.toLong(), seekFrom(1))
  }

  @Test
  fun estimateInsideFinalClusterReturnsToItsBoundary() {
    assertEquals(boundary.toLong(), seekFrom(boundary + cluster.size))
  }

  private fun seekFrom(estimate: Int): Long {
    val bytes = ByteArray(boundary + 8192)
    // The matching four bytes in this packet are followed by an invalid EBML size.
    cluster.copyInto(bytes, destinationOffset = 50, endIndex = 4)
    cluster.copyInto(bytes, destinationOffset = boundary)
    var cursor = estimate
    val reader = DataReader { buffer, offset, length ->
      if (cursor >= bytes.size) {
        C.RESULT_END_OF_INPUT
      } else {
        val count = minOf(bytes.size - cursor, length)
        bytes.copyInto(buffer, offset, cursor, cursor + count)
        cursor += count
        count
      }
    }
    val duration = 10_000_000L
    var aligned: Long? = null
    val delegate = object : Extractor {
      override fun sniff(input: ExtractorInput) = true
      override fun init(output: ExtractorOutput) = output.seekMap(SeekMap.Unseekable(duration))
      override fun seek(position: Long, timeUs: Long) {
        assertEquals(1_000_000L, timeUs)
        aligned = position
      }
      override fun read(input: ExtractorInput, seekPosition: PositionHolder) = Extractor.RESULT_END_OF_INPUT
      override fun release() = Unit
    }
    val extractor = CuelessSeekExtractorWrapper(delegate)
    extractor.init(object : ExtractorOutput {
      override fun track(id: Int, type: Int): TrackOutput = error("no tracks")
      override fun endTracks() = Unit
      override fun seekMap(seekMap: SeekMap) = Unit
    })
    extractor.seek(estimate.toLong(), 1_000_000L)
    var input = DefaultExtractorInput(reader, cursor.toLong(), bytes.size.toLong())
    val next = PositionHolder()
    repeat(1000) {
      when (extractor.read(input, next)) {
        Extractor.RESULT_SEEK -> {
          aligned?.let { return it }
          cursor = next.position.toInt()
          input = DefaultExtractorInput(reader, next.position, bytes.size.toLong())
        }
        Extractor.RESULT_END_OF_INPUT -> error("seek reached EOF")
      }
    }
    error("seek did not settle")
  }
}
