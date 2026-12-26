package com.chatllm.chat_llm

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object VideoProcessor {
    private const val TAG = "ChatLLM:VideoProc"
    private val workerExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun inspectAndExtractKeyframes(
        videoPath: String,
        outputDir: String,
        maxFrames: Int,
        maxDimension: Int,
        quality: Int,
        result: MethodChannel.Result
    ) {
        workerExecutor.execute {
            val retriever = MediaMetadataRetriever()
            try {
                val videoFile = File(videoPath)
                if (!videoFile.exists()) {
                    mainHandler.post {
                        result.error("FILE_NOT_FOUND", "Video file not found: $videoPath", null)
                    }
                    return@execute
                }

                val outDir = File(outputDir)
                if (!outDir.exists()) {
                    outDir.mkdirs()
                }

                retriever.setDataSource(videoPath)

                val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                val rawWidth = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
                val rawHeight = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
                val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                val mimeType = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE) ?: "video/mp4"
                val hasAudioStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)
                val hasAudio = hasAudioStr.equals("yes", ignoreCase = true) || hasAudioStr == "true"

                val width = if (rotation == 90 || rotation == 270) rawHeight else rawWidth
                val height = if (rotation == 90 || rotation == 270) rawWidth else rawHeight

                // 1. Extract crisp thumbnail
                val thumbTimeUs = if (durationMs > 1000L) min(durationMs / 10L, 1000L) * 1000L else 0L
                var thumbnailPath: String? = null
                val thumbBitmap = extractScaledBitmap(retriever, thumbTimeUs, width, height, 360, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                if (thumbBitmap != null) {
                    val thumbFile = File(outDir, "thumbnail.jpg")
                    FileOutputStream(thumbFile).use { fos ->
                        thumbBitmap.compress(Bitmap.CompressFormat.JPEG, 75, fos)
                    }
                    thumbBitmap.recycle()
                    thumbnailPath = thumbFile.absolutePath
                }

                // 2. Extract evenly spaced Smart Keyframes
                val frameCount = maxFrames.coerceIn(1, 16)
                val framesList = mutableListOf<Map<String, Any>>()
                val extractOption = if (durationMs in 1..12000L) {
                    MediaMetadataRetriever.OPTION_CLOSEST
                } else {
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                }

                for (i in 0 until frameCount) {
                    val tsMs = if (durationMs <= 0L || frameCount == 1) {
                        0L
                    } else {
                        ((durationMs * 0.96) * i.toDouble() / (frameCount - 1).toDouble()).roundToInt().toLong()
                    }
                    val timeUs = tsMs * 1000L

                    var bmp = extractScaledBitmap(retriever, timeUs, width, height, maxDimension, extractOption)
                    if (bmp == null && extractOption != MediaMetadataRetriever.OPTION_CLOSEST_SYNC) {
                        bmp = extractScaledBitmap(retriever, timeUs, width, height, maxDimension, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    }
                    if (bmp != null) {
                        val frameFile = File(outDir, String.format(Locale.US, "frame_%02d.jpg", i))
                        FileOutputStream(frameFile).use { fos ->
                            bmp.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(40, 95), fos)
                        }
                        bmp.recycle()
                        framesList.add(
                            mapOf(
                                "path" to frameFile.absolutePath,
                                "timestampMs" to tsMs
                            )
                        )
                    }
                }

                val payload = mapOf(
                    "durationMs" to durationMs,
                    "width" to width,
                    "height" to height,
                    "hasAudio" to hasAudio,
                    "mimeType" to mimeType,
                    "thumbnailPath" to (thumbnailPath ?: ""),
                    "frames" to framesList
                )

                mainHandler.post {
                    result.success(payload)
                }
            } catch (e: Exception) {
                Log.e(TAG, "inspectAndExtractKeyframes error", e)
                mainHandler.post {
                    result.error("VIDEO_INSPECT_ERROR", e.message ?: "Failed inspecting video", null)
                }
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {}
            }
        }
    }

    private fun extractScaledBitmap(
        retriever: MediaMetadataRetriever,
        timeUs: Long,
        videoWidth: Int,
        videoHeight: Int,
        maxDimension: Int,
        option: Int
    ): Bitmap? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1 && videoWidth > 0 && videoHeight > 0) {
                val maxSide = max(videoWidth, videoHeight)
                val scale = if (maxSide > maxDimension) maxDimension.toFloat() / maxSide.toFloat() else 1.0f
                val targetW = max(64, (videoWidth * scale).roundToInt())
                val targetH = max(64, (videoHeight * scale).roundToInt())
                retriever.getScaledFrameAtTime(timeUs, option, targetW, targetH)
            } else {
                val raw = retriever.getFrameAtTime(timeUs, option) ?: return null
                val maxSide = max(raw.width, raw.height)
                if (maxSide <= maxDimension) {
                    raw
                } else {
                    val scale = maxDimension.toFloat() / maxSide.toFloat()
                    val targetW = max(64, (raw.width * scale).roundToInt())
                    val targetH = max(64, (raw.height * scale).roundToInt())
                    val scaled = Bitmap.createScaledBitmap(raw, targetW, targetH, true)
                    if (scaled != raw) {
                        raw.recycle()
                    }
                    scaled
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Frame extraction failed at ${timeUs}us: ${e.message}")
            null
        }
    }

    @OptIn(markerClass = [UnstableApi::class])
    fun compressVideo(
        context: Context,
        inputPath: String,
        outputPath: String,
        targetHeight: Int,
        videoBitrate: Int,
        result: MethodChannel.Result
    ) {
        val replied = AtomicBoolean(false)
        fun replyOnce(payload: Map<String, Any?>) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post { result.success(payload) }
            }
        }

        mainHandler.post {
            try {
                val inFile = File(inputPath)
                if (!inFile.exists()) {
                    replyOnce(mapOf("success" to false, "error" to "Input video does not exist"))
                    return@post
                }

                val outFile = File(outputPath)
                outFile.parentFile?.mkdirs()
                if (outFile.exists()) {
                    outFile.delete()
                }

                val mediaItem = MediaItem.fromUri(Uri.fromFile(inFile))
                val effects = Effects(
                    emptyList(),
                    listOf(Presentation.createForHeight(targetHeight.coerceIn(240, 1080)))
                )
                val editedMediaItem = EditedMediaItem.Builder(mediaItem)
                    .setEffects(effects)
                    .build()

                val encoderFactory = DefaultEncoderFactory.Builder(context)
                    .setRequestedVideoEncoderSettings(
                        VideoEncoderSettings.Builder()
                            .setBitrate(videoBitrate.coerceIn(300_000, 4_000_000))
                            .build()
                    )
                    .build()

                val transformer = Transformer.Builder(context)
                    .setVideoMimeType(MimeTypes.VIDEO_H264)
                    .setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .setEncoderFactory(encoderFactory)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            val size = if (outFile.exists()) outFile.length() else 0L
                            replyOnce(
                                mapOf(
                                    "success" to (size > 0L),
                                    "outputPath" to outputPath,
                                    "sizeBytes" to size
                                )
                            )
                        }

                        override fun onError(
                            composition: Composition,
                            exportResult: ExportResult,
                            exportException: ExportException
                        ) {
                            Log.e(TAG, "Media3 Transformer error", exportException)
                            try {
                                if (outFile.exists()) outFile.delete()
                            } catch (_: Exception) {}
                            replyOnce(
                                mapOf(
                                    "success" to false,
                                    "error" to (exportException.message ?: "Compression failed")
                                )
                            )
                        }
                    })
                    .build()

                // Safety 120s watchdog timeout so caller never hangs indefinitely
                mainHandler.postDelayed({
                    if (!replied.get()) {
                        try {
                            transformer.cancel()
                        } catch (_: Exception) {}
                        replyOnce(mapOf("success" to false, "error" to "Video compression timed out"))
                    }
                }, 120_000L)

                transformer.start(editedMediaItem, outputPath)
            } catch (e: Exception) {
                Log.e(TAG, "compressVideo init error", e)
                replyOnce(mapOf("success" to false, "error" to (e.message ?: "Init error")))
            }
        }
    }
}
