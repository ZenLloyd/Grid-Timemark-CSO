package com.example.grid_and_timemark

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.KeyEvent
import androidx.annotation.OptIn
import androidx.core.content.FileProvider
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import com.google.common.collect.ImmutableList
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val CHANNEL = "id.tim.grid_and_timemark/updater"
    private val VIDEO_CHANNEL = "id.tim.grid_and_timemark/video_watermark"
    private val ioExecutor = Executors.newCachedThreadPool()
    private var pendingApkPath: String? = null
    private var videoMethodChannel: MethodChannel? = null
    private var volumeShutterEnabled: Boolean = false

    @OptIn(UnstableApi::class)
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "File path APK kosong", null)
                        return@setMethodCallHandler
                    }
                    val file = File(filePath)
                    if (!file.exists()) {
                        result.error("FILE_NOT_FOUND", "File APK tidak ditemukan: $filePath", null)
                        return@setMethodCallHandler
                    }

                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        pendingApkPath = filePath
                        val settingsIntent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(settingsIntent)
                        result.success("REQUESTING_PERMISSION")
                    } else {
                        launchApkInstaller(file)
                        result.success("INSTALLER_LAUNCHED")
                    }
                }
                else -> result.notImplemented()
            }
        }

        val vChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VIDEO_CHANNEL)
        videoMethodChannel = vChannel
        vChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVolumeShutterEnabled" -> {
                    volumeShutterEnabled = call.argument<Boolean>("enabled") ?: false
                    result.success(true)
                }
                "burnWatermark" -> {
                    val inputPath = call.argument<String>("inputPath")
                    val watermarkPath = call.argument<String>("watermarkPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (inputPath.isNullOrBlank() || watermarkPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Parameter path video/watermark tidak lengkap", null)
                        return@setMethodCallHandler
                    }
                    burnWatermarkOnVideo(inputPath, watermarkPath, outputPath, result)
                }
                "encodeJpeg" -> {
                    val rgba = call.argument<ByteArray>("rgba")
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val outputPath = call.argument<String>("outputPath")
                    val quality = call.argument<Int>("quality") ?: 93
                    if (rgba == null || width <= 0 || height <= 0 || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Parameter encodeJpeg tidak valid", null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        try {
                            val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                            bmp.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
                            FileOutputStream(File(outputPath)).use { fos ->
                                bmp.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(60, 100), fos)
                                fos.flush()
                            }
                            bmp.recycle()
                            runOnUiThread { result.success(outputPath) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("ENCODE_ERROR", e.message ?: "Gagal kompres JPEG", null)
                            }
                        }
                    }
                }
                "getVideoThumbnail" -> {
                    val videoPath = call.argument<String>("videoPath")
                    if (videoPath.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        val retriever = MediaMetadataRetriever()
                        try {
                            retriever.setDataSource(videoPath)
                            val frame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                            if (frame == null) {
                                runOnUiThread { result.success(null) }
                                return@execute
                            }
                            val maxDim = 480f
                            val scale = minOf(maxDim / frame.width, maxDim / frame.height, 1f)
                            val scaled = if (scale < 1f) {
                                Bitmap.createScaledBitmap(
                                    frame,
                                    (frame.width * scale).toInt().coerceAtLeast(1),
                                    (frame.height * scale).toInt().coerceAtLeast(1),
                                    true
                                )
                            } else {
                                frame
                            }
                            val baos = ByteArrayOutputStream()
                            scaled.compress(Bitmap.CompressFormat.JPEG, 82, baos)
                            if (scaled != frame) scaled.recycle()
                            frame.recycle()
                            val bytes = baos.toByteArray()
                            runOnUiThread { result.success(bytes) }
                        } catch (_: Exception) {
                            runOnUiThread { result.success(null) }
                        } finally {
                            try {
                                retriever.release()
                            } catch (_: Exception) {}
                        }
                    }
                }
                "openVideo" -> {
                    val videoPath = call.argument<String>("videoPath")
                    if (videoPath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Path video kosong", null)
                        return@setMethodCallHandler
                    }
                    val file = File(videoPath)
                    if (!file.exists()) {
                        result.error("FILE_NOT_FOUND", "Video tidak ditemukan", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            FileProvider.getUriForFile(this, "$packageName.update_provider", file)
                        } else {
                            Uri.fromFile(file)
                        }
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "video/*")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_VIDEO_ERROR", e.message ?: "Gagal membuka video", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @OptIn(UnstableApi::class)
    private fun burnWatermarkOnVideo(
        inputPath: String,
        watermarkPath: String,
        outputPath: String,
        result: MethodChannel.Result
    ) {
        val inputFile = File(inputPath)
        val wmFile = File(watermarkPath)
        if (!inputFile.exists() || !wmFile.exists()) {
            result.error("FILE_NOT_FOUND", "Video atau file watermark tidak ditemukan", null)
            return
        }

        val rawBitmap = BitmapFactory.decodeFile(wmFile.absolutePath)
        if (rawBitmap == null) {
            result.error("DECODE_ERROR", "Gagal membaca gambar watermark PNG", null)
            return
        }

        // Baca ukuran video asli (memperhitungkan rotasi portrait 90/270) agar watermark
        // proporsional tepat di posisi bawah/atas video tanpa gepeng.
        var displayW = 1080
        var displayH = 1920
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(inputFile.absolutePath)
            val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 1080
            val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 1920
            val rot = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rot == 90 || rot == 270) {
                displayW = h
                displayH = w
            } else {
                displayW = w
                displayH = h
            }
        } catch (_: Exception) {
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {}
        }

        // Buat kanvas transparan seukuran frame video dan tempel watermark tepat di tengah/bawah
        val finalBitmap = Bitmap.createBitmap(displayW, displayH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(finalBitmap)
        val scale = minOf(
            displayW.toFloat() / rawBitmap.width.toFloat(),
            displayH.toFloat() / rawBitmap.height.toFloat()
        )
        val scaledW = (rawBitmap.width * scale).toInt().coerceAtLeast(1)
        val scaledH = (rawBitmap.height * scale).toInt().coerceAtLeast(1)
        val scaledWm = Bitmap.createScaledBitmap(rawBitmap, scaledW, scaledH, true)
        val left = (displayW - scaledW) / 2f
        val top = (displayH - scaledH).toFloat()
        canvas.drawBitmap(scaledWm, left, top, null)
        if (scaledWm != rawBitmap) scaledWm.recycle()
        rawBitmap.recycle()

        val outFile = File(outputPath)
        if (outFile.exists()) outFile.delete()

        val overlay: TextureOverlay = BitmapOverlay.createStaticBitmapOverlay(finalBitmap)
        val overlayEffect = OverlayEffect(ImmutableList.of(overlay))
        val editedMediaItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(inputFile)))
            .setEffects(Effects(emptyList(), listOf(overlayEffect)))
            .build()

        var finished = false
        val transformer = Transformer.Builder(this)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    if (finished) return
                    finished = true
                    finalBitmap.recycle()
                    runOnUiThread { result.success(outputPath) }
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException
                ) {
                    if (finished) return
                    finished = true
                    finalBitmap.recycle()
                    runOnUiThread {
                        result.error(
                            "TRANSFORM_ERROR",
                            exportException.message ?: "Gagal menambahkan watermark ke video",
                            null
                        )
                    }
                }
            })
            .build()

        runOnUiThread {
            try {
                transformer.start(editedMediaItem, outputPath)
            } catch (e: Exception) {
                if (!finished) {
                    finished = true
                    finalBitmap.recycle()
                    result.error("START_ERROR", e.message ?: "Gagal memulai proses video", null)
                }
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (volumeShutterEnabled && keyCode == KeyEvent.KEYCODE_VOLUME_DOWN) {
            if (event == null || event.repeatCount == 0) {
                videoMethodChannel?.invokeMethod("onVolumeDownShutter", null)
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onResume() {
        super.onResume()
        val path = pendingApkPath
        if (path != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && packageManager.canRequestPackageInstalls()) {
            pendingApkPath = null
            val file = File(path)
            if (file.exists()) {
                launchApkInstaller(file)
            }
        }
    }

    private fun launchApkInstaller(file: File) {
        val uri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            FileProvider.getUriForFile(
                this,
                "$packageName.update_provider",
                file
            )
        } else {
            Uri.fromFile(file)
        }

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
    }
}
