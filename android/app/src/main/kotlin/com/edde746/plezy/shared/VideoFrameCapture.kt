package com.edde746.plezy.shared

import android.app.Activity
import android.content.ContentValues
import android.graphics.Bitmap
import android.graphics.RectF
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

internal data class BackdropCapture(
  val bytes: ByteArray,
  val left: Double,
  val top: Double,
  val width: Double,
  val height: Double
)

/**
 * Copies the current video plane into the gallery. Works for both cores
 * because it reads the shared [PlayerSurfaceHost] SurfaceView. Subtitles are
 * included only when the core renders them into that plane; danmaku and the
 * HUD are Flutter layers and never are. Protected (DRM) surfaces fail with a
 * copy error.
 */
internal object VideoFrameCapture {
  private val captureThread by lazy { HandlerThread("PlezyFrameCapture").apply { start() } }
  private val captureHandler by lazy { Handler(captureThread.looper) }

  fun capture(activity: Activity, onResult: (Result<String>) -> Unit) {
    copy(activity, PlayerSurfaceHost.videoSurface, maxEdge = null, encode = { save(activity, it) }, onResult = onResult)
  }

  fun captureBackdrop(activity: Activity, onResult: (Result<BackdropCapture>) -> Unit) {
    val surface = PlayerSurfaceHost.videoSurface
    val content = activity.findViewById<View>(android.R.id.content)
    val bounds = if (surface != null &&
      surface.width > 0 &&
      surface.height > 0 &&
      content != null &&
      content.width > 0 &&
      content.height > 0
    ) {
      val surfaceLocation = IntArray(2)
      val contentLocation = IntArray(2)
      surface.getLocationInWindow(surfaceLocation)
      content.getLocationInWindow(contentLocation)
      val width = content.width.toDouble()
      val height = content.height.toDouble()
      RectF(
        ((surfaceLocation[0] - contentLocation[0]) / width).toFloat(),
        ((surfaceLocation[1] - contentLocation[1]) / height).toFloat(),
        ((surfaceLocation[0] - contentLocation[0] + surface.width) / width).toFloat(),
        ((surfaceLocation[1] - contentLocation[1] + surface.height) / height).toFloat()
      )
    } else {
      RectF(0f, 0f, 1f, 1f)
    }
    copy(activity, surface, maxEdge = 320, encode = { bitmap ->
      val bytes = ByteArrayOutputStream().use { output ->
        check(bitmap.compress(Bitmap.CompressFormat.JPEG, 80, output))
        output.toByteArray()
      }
      BackdropCapture(bytes, bounds.left.toDouble(), bounds.top.toDouble(), bounds.width().toDouble(), bounds.height().toDouble())
    }, onResult = onResult)
  }

  private fun <T> copy(
    activity: Activity,
    surface: SurfaceView?,
    maxEdge: Int?,
    encode: (Bitmap) -> T,
    onResult: (Result<T>) -> Unit
  ) {
    if (surface == null || surface.width <= 0 || surface.height <= 0) {
      onResult(Result.failure(IllegalStateException("no_video_surface")))
      return
    }
    val scale = maxEdge?.let { minOf(1.0, it.toDouble() / maxOf(surface.width, surface.height)) } ?: 1.0
    val bitmap = Bitmap.createBitmap(
      (surface.width * scale).roundToInt().coerceAtLeast(1),
      (surface.height * scale).roundToInt().coerceAtLeast(1),
      Bitmap.Config.ARGB_8888
    )
    val main = Handler(activity.mainLooper)
    fun finish(outcome: Result<T>) {
      bitmap.recycle()
      main.post { onResult(outcome) }
    }
    try {
      PixelCopy.request(surface, bitmap, { copyResult ->
        finish(
          if (copyResult == PixelCopy.SUCCESS) {
            runCatching { encode(bitmap) }
          } else {
            Result.failure(IllegalStateException("pixel_copy_$copyResult"))
          }
        )
      }, captureHandler)
    } catch (error: IllegalArgumentException) {
      finish(Result.failure(error))
    }
  }

  private fun save(activity: Activity, bitmap: Bitmap): String {
    val name = "Velo_" + SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.US).format(Date()) + ".png"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val resolver = activity.contentResolver
      val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, name)
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Velo")
        put(MediaStore.Images.Media.IS_PENDING, 1)
      }
      val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        ?: throw IllegalStateException("media_store_insert")
      try {
        resolver.openOutputStream(uri)?.use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
          ?: throw IllegalStateException("media_store_open")
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
      } catch (error: Throwable) {
        resolver.delete(uri, null, null)
        throw error
      }
      return uri.toString()
    }
    // Pre-Q needs storage permission for shared Pictures; the app-specific
    // directory needs none and is still reachable from a file manager.
    val dir = File(activity.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "Velo").apply { mkdirs() }
    val file = File(dir, name)
    FileOutputStream(file).use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    return file.absolutePath
  }
}
