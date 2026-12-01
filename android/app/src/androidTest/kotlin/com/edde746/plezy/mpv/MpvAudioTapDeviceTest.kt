package com.edde746.plezy.mpv

import android.app.Activity
import android.content.Intent
import android.util.Log
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.edde746.plezy.exoplayer.ExoPlayerCore
import com.edde746.plezy.exoplayer.ExoPlayerDelegate
import com.edde746.plezy.shared.PlayerDelegate
import java.net.InetAddress
import java.net.ServerSocket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MpvAudioTapDeviceTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()

  @Test
  fun mpvRedirectRequestsAreIdenticalWithCaptureEnabled() = withActivity { activity ->
    val withoutCapture = WaveServer(3).use { server ->
      withMpv(activity) { core, events ->
        open(core, server.url)
        events.awaitEnd()
        assertTrue(events.pcm.isEmpty())
      }
      server.requests.toList()
    }
    val withCapture = WaveServer(3).use { server ->
      withMpv(activity) { core, events ->
        instrumentation.runOnMainSync { core.setAudioTapEnabled(true, SERIAL) }
        open(core, server.url)
        val first = events.awaitPcm()
        assertTrue(first.timeMs in 0..750)
        assertTrue(first.discontinuity)
        assertTrue(events.awaitPcm().timeMs > first.timeMs)
        events.awaitEnd()
      }
      server.requests.toList()
    }
    assertTrue(withoutCapture.any { it.startsWith("/play ") })
    assertTrue(withoutCapture.any { it.startsWith("/cdn/episode.wav ") })
    Log.i(TAG, "HTTP request comparison capture off=$withoutCapture on=$withCapture")
    assertEquals(withoutCapture, withCapture)
  }

  @Test
  fun mpvCaptureRestartsAfterSeekAndReturnsAfterNormalSpeed() = withActivity { activity ->
    WaveServer(20).use { server ->
      withMpv(activity) { core, events ->
        instrumentation.runOnMainSync { core.setAudioTapEnabled(true, SERIAL) }
        open(core, server.url)
        events.awaitPcm()
        command(core, "seek", "8", "absolute+exact")
        val afterSeek = events.awaitPcm { it.timeMs in 7900..8750 }
        assertTrue(afterSeek.discontinuity)
        setProperty(core, "pause", "yes")
        setProperty(core, "speed", "1.5")
        // Seek while paused to flush any pre-speed frames from the PCM queue.
        command(core, "seek", "12", "absolute+exact")
        events.pcm.clear()
        setProperty(core, "pause", "no")
        assertNull("Stretched PCM must be ignored", events.pcm.poll(1, TimeUnit.SECONDS))
        setProperty(core, "speed", "1.0")
        assertTrue(events.awaitPcm { it.timeMs >= 12000 }.discontinuity)
      }
    }
  }

  @Test
  fun exoPlayerCaptureUsesMediaTimeAfterRedirectAndSeek() = withActivity { activity ->
    WaveServer(16).use { server ->
      val events = PlaybackEvents()
      lateinit var core: ExoPlayerCore
      instrumentation.runOnMainSync {
        core = ExoPlayerCore(activity)
        core.delegate = events
        assertTrue(core.initialize(tunnelingEnabled = false))
        core.setAudioTapEnabled(true, SERIAL)
        core.open(server.url, null, 0, true, 1)
      }
      try {
        assertTrue(events.awaitPcm().timeMs in 0..750)
        instrumentation.runOnMainSync { core.seekTo(8000) }
        val afterSeek = events.awaitPcm { it.timeMs in 7900..8750 }
        assertTrue(afterSeek.discontinuity)
      } finally {
        instrumentation.runOnMainSync { core.dispose() }
      }
    }
  }

  private fun withActivity(test: (Activity) -> Unit) {
    val context = instrumentation.targetContext
    val intent = Intent().setClassName(context, MpvLifecycleTestActivityName)
    // The empty host is debug-only; MpvPlayerReachabilityTest owns minified JNI verification.
    assumeTrue("Requires debug host activity", context.packageManager.resolveActivity(intent, 0) != null)
    ActivityScenario.launch<Activity>(intent).use { scenario ->
      lateinit var activity: Activity
      scenario.onActivity { activity = it }
      test(activity)
    }
  }

  private fun withMpv(activity: Activity, test: (MpvPlayerCore, PlaybackEvents) -> Unit) {
    val events = PlaybackEvents()
    lateinit var core: MpvPlayerCore
    val initialized = CountDownLatch(1)
    var succeeded = false
    instrumentation.runOnMainSync {
      core = MpvPlayerCore(activity, false, true, 1f, "warn")
      core.delegate = events
      core.initialize {
        succeeded = it
        initialized.countDown()
      }
    }
    try {
      assertTrue("mpv initialize timed out", initialized.await(15, TimeUnit.SECONDS))
      assertTrue("mpv initialize failed", succeeded)
      test(core, events)
    } finally {
      val disposed = CountDownLatch(1)
      instrumentation.runOnMainSync { core.dispose(false, disposed::countDown) }
      assertTrue("mpv dispose timed out", disposed.await(15, TimeUnit.SECONDS))
      instrumentation.runOnMainSync { events.pcm.clear() }
      assertNull("PCM arrived after dispose", events.pcm.poll(250, TimeUnit.MILLISECONDS))
    }
  }

  private fun open(core: MpvPlayerCore, url: String) {
    val observed = CountDownLatch(1)
    instrumentation.runOnMainSync {
      core.observeProperty("eof-reached", "flag") { observed.countDown() }
      core.setVisible(true)
    }
    assertTrue("Observing eof-reached timed out", observed.await(15, TimeUnit.SECONDS))
    command(core, "loadfile", url)
    setProperty(core, "pause", "no")
  }

  private fun command(core: MpvPlayerCore, vararg arguments: String) {
    val completed = CountDownLatch(1)
    var succeeded = false
    instrumentation.runOnMainSync {
      core.command(arrayOf(*arguments)) {
        succeeded = it
        completed.countDown()
      }
    }
    assertTrue("${arguments.first()} timed out", completed.await(15, TimeUnit.SECONDS))
    assertTrue("${arguments.first()} failed", succeeded)
  }

  private fun setProperty(core: MpvPlayerCore, name: String, value: String) {
    val completed = CountDownLatch(1)
    var result: Result<Unit>? = null
    instrumentation.runOnMainSync {
      core.setProperty(name, value) {
        result = it
        completed.countDown()
      }
    }
    assertTrue("Setting $name timed out", completed.await(15, TimeUnit.SECONDS))
    checkNotNull(result).getOrThrow()
  }

  private data class Pcm(val timeMs: Long, val discontinuity: Boolean, val rate: Int, val serial: Long, val bytes: ByteArray)

  private class PlaybackEvents :
    PlayerDelegate,
    ExoPlayerDelegate {
    private val ended = CountDownLatch(1)
    private val result = AtomicReference<Map<String, Any>?>()
    val pcm = LinkedBlockingQueue<Pcm>()

    private val eof = CountDownLatch(1)

    override fun onPropertyChange(name: String, value: Any?) {
      if (name == "eof-reached" && value == true) eof.countDown()
    }

    override fun onEvent(name: String, data: Map<String, Any>?) {
      if (name == "audioPcm" && data != null) {
        pcm.offer(
          Pcm(
            (data.getValue("mediaStartMs") as Number).toLong(),
            data.getValue("discontinuity") as Boolean,
            (data.getValue("sampleRateHz") as Number).toInt(),
            (data.getValue("serial") as Number).toLong(),
            data.getValue("pcm") as ByteArray
          )
        )
      } else if (name == "end-file") {
        result.set(data)
        ended.countDown()
      }
    }

    fun awaitEnd() {
      assertTrue("Playback did not finish (end-file=${result.get()})", eof.await(15, TimeUnit.SECONDS))
      assertNull("Unexpected end-file error: ${result.get()}", result.get())
    }

    fun awaitPcm(accept: (Pcm) -> Boolean = { true }): Pcm {
      val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(12)
      while (true) {
        val remaining = deadline - System.nanoTime()
        val batch = if (remaining > 0) pcm.poll(remaining, TimeUnit.NANOSECONDS) else null
        assertNotNull("No matching PCM batch; playback termination: ${result.get()}", batch)
        checkNotNull(batch)
        assertEquals(SERIAL, batch.serial)
        assertEquals(11025, batch.rate)
        assertEquals(11024, batch.bytes.size)
        val samples = ByteBuffer.wrap(batch.bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val peak = (0 until samples.limit()).maxOf { kotlin.math.abs(samples[it].toInt()) }
        assertTrue("Unexpected PCM peak $peak", peak in 2000..13000)
        if (accept(batch)) return batch
      }
    }
  }

  private class WaveServer(seconds: Int) : AutoCloseable {
    private val wave = wave(seconds)
    private val listener = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    val requests = CopyOnWriteArrayList<String>()
    val url = "http://127.0.0.1:${listener.localPort}/play"
    private val acceptor = thread(isDaemon = true, name = "pcm-fixture-http") {
      while (!listener.isClosed) {
        val socket = try {
          listener.accept()
        } catch (error: java.net.SocketException) {
          if (listener.isClosed) break else throw error
        }
        socket.use {
          it.soTimeout = 3000
          val input = it.getInputStream().bufferedReader(Charsets.US_ASCII)
          val request = input.readLine() ?: return@use
          val (method, path) = request.split(' ')
          var range: String? = null
          while (true) {
            val header = input.readLine() ?: break
            if (header.isEmpty()) break
            if (header.startsWith("Range:", ignoreCase = true)) range = header.substringAfter(':').trim()
          }
          requests.add("$path $method ${range.orEmpty()}")
          val output = it.getOutputStream().buffered()
          if (path == "/play") {
            output.write("HTTP/1.1 302 Found\r\nLocation: /cdn/episode.wav\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
          } else {
            check(path == "/cdn/episode.wav")
            val first = range?.substringAfter("bytes=")?.substringBefore('-')?.toIntOrNull() ?: 0
            val last = range?.substringAfter('-')?.toIntOrNull()?.coerceAtMost(wave.lastIndex) ?: wave.lastIndex
            val valid = first in 0..last && last <= wave.lastIndex
            val count = if (valid) last - first + 1 else 0
            val status = if (!valid) {
              "416 Range Not Satisfiable"
            } else if (range == null) {
              "200 OK"
            } else {
              "206 Partial Content"
            }
            val contentRange = if (!valid) {
              "Content-Range: bytes */${wave.size}\r\n"
            } else if (range != null) {
              "Content-Range: bytes $first-$last/${wave.size}\r\n"
            } else {
              ""
            }
            output.write(
              (
                "HTTP/1.1 $status\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\n" +
                  "Content-Length: $count\r\n${contentRange}Connection: close\r\n\r\n"
                ).toByteArray()
            )
            if (valid && method == "GET") {
              try {
                output.write(wave, first, count)
              } catch (_: java.net.SocketException) {
                return@use
              }
            }
          }
          try {
            output.flush()
          } catch (_: java.net.SocketException) { /* Client may have sought. */ }
        }
      }
    }

    override fun close() {
      listener.close()
      acceptor.join(4000)
    }
  }

  private companion object {
    const val TAG = "MpvAudioTapDeviceTest"
    const val SERIAL = 946L
    const val MpvLifecycleTestActivityName = "com.edde746.plezy.mpv.MpvLifecycleTestActivity"

    fun wave(seconds: Int): ByteArray {
      val rate = 48000
      val frames = rate * seconds
      val bytes = frames * 4
      val buffer = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
      buffer.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
      buffer.putShort(1).putShort(2).putInt(rate).putInt(rate * 4).putShort(4).putShort(16)
      buffer.put("data".toByteArray()).putInt(bytes)
      repeat(frames) { frame ->
        val sample = (sin(2 * PI * 440 * frame / rate) * 10000).toInt().toShort()
        buffer.putShort(sample).putShort(sample)
      }
      return buffer.array()
    }
  }
}
