package com.fluttercavalry.saf_util

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC
import android.net.Uri
import android.os.Build
import kotlin.math.roundToInt

internal fun extractVideoFrame(
  context: Context,
  uri: Uri,
  width: Int,
  height: Int,
  retriever: MediaMetadataRetriever = MediaMetadataRetriever()
): Bitmap? = try {
  require(width > 0 && height > 0) { "Video thumbnail dimensions must be positive" }
  retriever.setDataSource(context, uri)
  if (Build.VERSION.SDK_INT >= 27) {
    retriever.getScaledFrameAtTime(-1, OPTION_CLOSEST_SYNC, width, height)
  } else {
    retriever.frameAtTime?.let { frame ->
      if (frame.width <= width && frame.height <= height) {
        frame
      } else {
        val scale = minOf(width.toDouble() / frame.width, height.toDouble() / frame.height)
        try {
          Bitmap.createScaledBitmap(
            frame,
            (frame.width * scale).roundToInt().coerceAtLeast(1),
            (frame.height * scale).roundToInt().coerceAtLeast(1),
            true
          )
        } finally {
          frame.recycle()
        }
      }
    }
  }
} finally {
  retriever.release()
}
