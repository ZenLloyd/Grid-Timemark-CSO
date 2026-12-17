package com.example.grid_and_timemark

import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import androidx.annotation.OptIn
import androidx.core.content.FileProvider
import androidx.exifinterface.media.ExifInterface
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
import io.flutter.embedding.android.FlutterView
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
    private var activeDownloadId: Long = -1L
    private var activeDownloadFilePath: String? = null
    private var downloadReceiverRegistered: Boolean = false
    private var videoMethodChannel: MethodChannel? = null
    private var volumeShutterEnabled: Boolean = false

    private val downloadCompleteReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            when (intent.action) {
                DownloadManager.ACTION_DOWNLOAD_COMPLETE -> {
                    val completedId = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
                    if (completedId == -1L || completedId != activeDownloadId) return
                    val dm = getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager ?: return
                    val query = DownloadManager.Query().setFilterById(completedId)
                    dm.query(query)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val statusIdx = cursor.getColumnIndex(DownloadManager.COLUMN_STATUS)
                            val status = if (statusIdx >= 0) cursor.getInt(statusIdx) else -1
                            if (status == DownloadManager.STATUS_SUCCESSFUL) {
                                val path = activeDownloadFilePath
                                if (!path.isNullOrBlank()) {
                                    val file = File(path)
                                    if (file.exists() && file.length() > 100 * 1024) {
                                        runOnUiThread {
                                            requestOrLaunchApkInstaller(file)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                DownloadManager.ACTION_NOTIFICATION_CLICKED -> {
                    val path = activeDownloadFilePath
                    if (!path.isNullOrBlank()) {
                        val file = File(path)
                        if (file.exists() && file.length() > 100 * 1024) {
                            runOnUiThread {
                                requestOrLaunchApkInstaller(file)
                            }
                        }
                    }
                }
            }
        }
    }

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
                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_URL", "URL kosong", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_URL_ERROR", e.message ?: "Gagal membuka browser", null)
                    }
                }
                "startBackgroundDownload" -> {
                    val url = call.argument<String>("url")
                    val title = call.argument<String>("title") ?: "Grid & TimeMark Update"
                    val description = call.argument<String>("description") ?: "Mengunduh pembaruan aplikasi..."
                    val fileName = call.argument<String>("fileName") ?: "Grid_TimeMark_update.apk"
                    if (url.isNullOrBlank()) {
                        result.error("INVALID_URL", "URL unduhan kosong", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
                        if (dm == null) {
                            result.error("NO_DOWNLOAD_MANAGER", "DownloadManager tidak tersedia", null)
                            return@setMethodCallHandler
                        }
                        if (activeDownloadId != -1L) {
                            try { dm.remove(activeDownloadId) } catch (_: Exception) {}
                        }
                        val downloadsDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                        val targetFile = File(downloadsDir, fileName)
                        if (targetFile.exists()) {
                            targetFile.delete()
                        }

                        ensureDownloadReceiverRegistered()

                        val request = DownloadManager.Request(Uri.parse(url)).apply {
                            setTitle(title)
                            setDescription(description)
                            setMimeType("application/vnd.android.package-archive")
                            setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                            setDestinationInExternalFilesDir(
                                this@MainActivity,
                                Environment.DIRECTORY_DOWNLOADS,
                                fileName
                            )
                            setAllowedOverMetered(true)
                            setAllowedOverRoaming(true)
                        }

                        val downloadId = dm.enqueue(request)
                        activeDownloadId = downloadId
                        activeDownloadFilePath = targetFile.absolutePath

                        result.success(
                            mapOf(
                                "downloadId" to downloadId,
                                "filePath" to targetFile.absolutePath
                            )
                        )
                    } catch (e: Exception) {
                        result.error("DOWNLOAD_START_ERROR", e.message ?: "Gagal memulai unduhan latar belakang", null)
                    }
                }
                "getDownloadProgress" -> {
                    val downloadId = (call.argument<Number>("downloadId")?.toLong()) ?: activeDownloadId
                    if (downloadId <= 0L) {
                        result.success(mapOf("status" to "NONE", "receivedBytes" to 0L, "totalBytes" to -1L))
                        return@setMethodCallHandler
                    }
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
                        if (dm == null) {
                            result.success(mapOf("status" to "FAILED", "receivedBytes" to 0L, "totalBytes" to -1L))
                            return@setMethodCallHandler
                        }
                        val query = DownloadManager.Query().setFilterById(downloadId)
                        var statusStr = "UNKNOWN"
                        var received = 0L
                        var total = -1L
                        var reason = 0
                        dm.query(query)?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val stIdx = cursor.getColumnIndex(DownloadManager.COLUMN_STATUS)
                                val dlIdx = cursor.getColumnIndex(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                                val totIdx = cursor.getColumnIndex(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                                val rsnIdx = cursor.getColumnIndex(DownloadManager.COLUMN_REASON)
                                val st = if (stIdx >= 0) cursor.getInt(stIdx) else -1
                                received = if (dlIdx >= 0) cursor.getLong(dlIdx) else 0L
                                total = if (totIdx >= 0) cursor.getLong(totIdx) else -1L
                                reason = if (rsnIdx >= 0) cursor.getInt(rsnIdx) else 0
                                statusStr = when (st) {
                                    DownloadManager.STATUS_PENDING -> "PENDING"
                                    DownloadManager.STATUS_RUNNING -> "RUNNING"
                                    DownloadManager.STATUS_PAUSED -> "PAUSED"
                                    DownloadManager.STATUS_SUCCESSFUL -> "SUCCESSFUL"
                                    DownloadManager.STATUS_FAILED -> "FAILED"
                                    else -> "UNKNOWN"
                                }
                            } else {
                                statusStr = "CANCELLED"
                            }
                        }
                        result.success(
                            mapOf(
                                "status" to statusStr,
                                "receivedBytes" to received,
                                "totalBytes" to total,
                                "reason" to reason,
                                "filePath" to (activeDownloadFilePath ?: "")
                            )
                        )
                    } catch (e: Exception) {
                        result.error("PROGRESS_ERROR", e.message ?: "Gagal membaca progress unduhan", null)
                    }
                }
                "cancelBackgroundDownload" -> {
                    val downloadId = (call.argument<Number>("downloadId")?.toLong()) ?: activeDownloadId
                    try {
                        if (downloadId > 0L) {
                            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as? DownloadManager
                            dm?.remove(downloadId)
                            if (downloadId == activeDownloadId) {
                                activeDownloadId = -1L
                            }
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CANCEL_ERROR", e.message ?: "Gagal membatalkan unduhan", null)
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
                "captureWindowRegion" -> {
                    val left = call.argument<Int>("left") ?: 0
                    val top = call.argument<Int>("top") ?: 0
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val outputPath = call.argument<String>("outputPath")
                    val quality = call.argument<Int>("quality") ?: 94
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || width <= 0 || height <= 0 || outputPath.isNullOrBlank()) {
                        result.error("UNSUPPORTED", "PixelCopy tidak tersedia atau ukuran tidak valid", null)
                        return@setMethodCallHandler
                    }
                    captureWindowRegionFast(left, top, width, height, outputPath, quality, result)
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
                "compositePhotoWithWatermark" -> {
                    val rawPhotoPath = call.argument<String>("rawPhotoPath")
                    val watermarkRgba = call.argument<ByteArray>("watermarkRgba")
                    val wmWidth = call.argument<Int>("wmWidth") ?: 0
                    val wmHeight = call.argument<Int>("wmHeight") ?: 0
                    val targetAspectRatio = call.argument<Double>("targetAspectRatio") ?: 0.75
                    val mirrorHorizontal = call.argument<Boolean>("mirrorHorizontal") ?: false
                    val outputPath = call.argument<String>("outputPath")
                    val quality = call.argument<Int>("quality") ?: 93
                    if (rawPhotoPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Parameter compositePhotoWithWatermark tidak lengkap", null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        try {
                            val saved = compositePhotoNative(
                                rawPhotoPath = rawPhotoPath,
                                watermarkRgba = watermarkRgba,
                                wmWidth = wmWidth,
                                wmHeight = wmHeight,
                                targetAspectRatio = targetAspectRatio,
                                mirrorHorizontal = mirrorHorizontal,
                                outputPath = outputPath,
                                quality = quality
                            )
                            runOnUiThread { result.success(saved) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("COMPOSITE_ERROR", e.message ?: "Gagal menggabungkan watermark foto", null)
                            }
                        }
                    }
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

    private fun findFirstView(root: View, predicate: (View) -> Boolean): View? {
        if (predicate(root)) return root
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                val found = findFirstView(root.getChildAt(i), predicate)
                if (found != null) return found
            }
        }
        return null
    }

    private fun isBitmapAllBlackOrTransparent(bmp: Bitmap): Boolean {
        val w = bmp.width
        val h = bmp.height
        if (w <= 0 || h <= 0) return true
        val steps = 7
        for (iy in 1..steps) {
            val y = (h * iy) / (steps + 1)
            for (ix in 1..steps) {
                val x = (w * ix) / (steps + 1)
                val px = bmp.getPixel(x, y)
                val a = (px ushr 24) and 0xFF
                val r = (px ushr 16) and 0xFF
                val g = (px ushr 8) and 0xFF
                val b = px and 0xFF
                if (a > 0 && (r > 2 || g > 2 || b > 2)) {
                    return false
                }
            }
        }
        return true
    }

    private fun captureWindowRegionFast(
        left: Int,
        top: Int,
        width: Int,
        height: Int,
        outputPath: String,
        quality: Int,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("UNSUPPORTED", "Membutuhkan Android 8+", null)
            return
        }
        val win = window
        val decor = win.decorView
        val contentView = decor.findViewById<View>(android.R.id.content)
        val flutterView = findFirstView(contentView ?: decor) { it is FlutterView }
        val baseView = flutterView ?: contentView ?: decor
        val baseLoc = IntArray(2)
        baseView.getLocationInWindow(baseLoc)

        // Flutter Android (RenderMode.surface) menggambar semua UI & CameraPreview
        // Texture ke FlutterSurfaceView (SurfaceView), bukan langsung ke Window surface.
        val surfaceView = findFirstView(baseView) { v ->
            v is SurfaceView &&
                v.visibility == View.VISIBLE &&
                v.width > 0 &&
                v.height > 0 &&
                v.holder?.surface?.isValid == true
        } as? SurfaceView

        val srcRect: Rect
        val cropW: Int
        val cropH: Int

        if (surfaceView != null) {
            val surfaceLoc = IntArray(2)
            surfaceView.getLocationInWindow(surfaceLoc)
            val frame = surfaceView.holder.surfaceFrame
            val surfaceW = if (frame.width() > 0) frame.width() else surfaceView.width
            val surfaceH = if (frame.height() > 0) frame.height() else surfaceView.height
            val scaleX = if (surfaceView.width > 0) surfaceW.toFloat() / surfaceView.width.toFloat() else 1f
            val scaleY = if (surfaceView.height > 0) surfaceH.toFloat() / surfaceView.height.toFloat() else 1f

            val relLeft = ((left + baseLoc[0] - surfaceLoc[0]) * scaleX).toInt()
            val relTop = ((top + baseLoc[1] - surfaceLoc[1]) * scaleY).toInt()
            val scaledW = (width * scaleX).toInt()
            val scaledH = (height * scaleY).toInt()

            val x0 = relLeft.coerceIn(0, (surfaceW - 1).coerceAtLeast(0))
            val y0 = relTop.coerceIn(0, (surfaceH - 1).coerceAtLeast(0))
            val x1 = (x0 + scaledW).coerceIn(x0 + 1, surfaceW.coerceAtLeast(1))
            val y1 = (y0 + scaledH).coerceIn(y0 + 1, surfaceH.coerceAtLeast(1))
            srcRect = Rect(x0, y0, x1, y1)
            cropW = (x1 - x0).coerceAtLeast(1)
            cropH = (y1 - y0).coerceAtLeast(1)
        } else {
            val maxW = decor.width.coerceAtLeast(1)
            val maxH = decor.height.coerceAtLeast(1)
            val x0 = (baseLoc[0] + left).coerceIn(0, maxW - 1)
            val y0 = (baseLoc[1] + top).coerceIn(0, maxH - 1)
            val x1 = (x0 + width).coerceIn(x0 + 1, maxW)
            val y1 = (y0 + height).coerceIn(y0 + 1, maxH)
            srcRect = Rect(x0, y0, x1, y1)
            cropW = (x1 - x0).coerceAtLeast(1)
            cropH = (y1 - y0).coerceAtLeast(1)
        }

        val bmp = Bitmap.createBitmap(cropW, cropH, Bitmap.Config.ARGB_8888)
        val listener = PixelCopy.OnPixelCopyFinishedListener { copyResult ->
            if (copyResult == PixelCopy.SUCCESS) {
                ioExecutor.execute {
                    try {
                        if (isBitmapAllBlackOrTransparent(bmp)) {
                            bmp.recycle()
                            runOnUiThread {
                                result.error("PIXELCOPY_BLANK", "Hasil PixelCopy kosong/hitam", null)
                            }
                            return@execute
                        }
                        val outFile = File(outputPath)
                        FileOutputStream(outFile).use { fos ->
                            bmp.compress(
                                Bitmap.CompressFormat.JPEG,
                                quality.coerceIn(75, 100),
                                fos
                            )
                            fos.flush()
                        }
                        bmp.recycle()
                        runOnUiThread { result.success(outFile.absolutePath) }
                    } catch (e: Exception) {
                        bmp.recycle()
                        runOnUiThread {
                            result.error("SAVE_ERROR", e.message ?: "Gagal menyimpan JPEG", null)
                        }
                    }
                }
            } else {
                bmp.recycle()
                runOnUiThread {
                    result.error("PIXELCOPY_FAILED", "PixelCopy gagal (code=$copyResult)", null)
                }
            }
        }

        try {
            val handler = Handler(Looper.getMainLooper())
            if (surfaceView != null) {
                PixelCopy.request(surfaceView, srcRect, bmp, listener, handler)
            } else {
                PixelCopy.request(win, srcRect, bmp, listener, handler)
            }
        } catch (e: Exception) {
            bmp.recycle()
            result.error("PIXELCOPY_ERROR", e.message ?: "Gagal menangkap layar kamera", null)
        }
    }

    private fun compositePhotoNative(
        rawPhotoPath: String,
        watermarkRgba: ByteArray?,
        wmWidth: Int,
        wmHeight: Int,
        targetAspectRatio: Double,
        mirrorHorizontal: Boolean,
        outputPath: String,
        quality: Int
    ): String {
        val rawFile = File(rawPhotoPath)
        if (!rawFile.exists()) {
            throw IllegalStateException("File foto mentah tidak ditemukan")
        }

        // 1. Baca dimensi & EXIF orientation tanpa memuat seluruh bitmap ke RAM
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(rawPhotoPath, bounds)
        val rawW = bounds.outWidth.coerceAtLeast(1)
        val rawH = bounds.outHeight.coerceAtLeast(1)

        // Downsample aman ke ~2200px agar decode < 50ms & hemat RAM tapi tetap Ultra HD
        var sampleSize = 1
        val maxDim = maxOf(rawW, rawH)
        while (maxDim / (sampleSize * 2) >= 2000) {
            sampleSize *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        var photoBmp = BitmapFactory.decodeFile(rawPhotoPath, decodeOpts)
            ?: throw IllegalStateException("Gagal membaca foto kamera")

        // 2. Terapkan rotasi EXIF + cermin kamera depan
        val exif = try { ExifInterface(rawPhotoPath) } catch (_: Exception) { null }
        val orientation = exif?.getAttributeInt(
            ExifInterface.TAG_ORIENTATION,
            ExifInterface.ORIENTATION_NORMAL
        ) ?: ExifInterface.ORIENTATION_NORMAL

        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
        }
        if (mirrorHorizontal) {
            matrix.postScale(-1f, 1f)
        }

        if (!matrix.isIdentity) {
            val rotated = Bitmap.createBitmap(
                photoBmp, 0, 0, photoBmp.width, photoBmp.height, matrix, true
            )
            if (rotated != photoBmp) photoBmp.recycle()
            photoBmp = rotated
        }

        // 3. Center-crop tepat ke rasio viewfinder (4:3, 16:9, 1:1, atau Full — 100% anti-gepeng)
        val safeRatio = targetAspectRatio.coerceIn(0.3, 3.0)
        val curW = photoBmp.width.toDouble()
        val curH = photoBmp.height.toDouble()
        val curRatio = curW / curH

        var cropX = 0
        var cropY = 0
        var cropW = photoBmp.width
        var cropH = photoBmp.height

        if (curRatio > safeRatio + 0.005) {
            cropW = (curH * safeRatio).toInt().coerceIn(1, photoBmp.width)
            cropX = ((photoBmp.width - cropW) / 2).coerceAtLeast(0)
        } else if (curRatio < safeRatio - 0.005) {
            cropH = (curW / safeRatio).toInt().coerceIn(1, photoBmp.height)
            cropY = ((photoBmp.height - cropH) / 2).coerceAtLeast(0)
        }

        val outBmp = Bitmap.createBitmap(cropW, cropH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(outBmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(
            photoBmp,
            Rect(cropX, cropY, cropX + cropW, cropY + cropH),
            Rect(0, 0, cropW, cropH),
            paint
        )
        photoBmp.recycle()

        // 4. Tempel overlay TimeMark transparan tepat seukuran frame hasil crop
        if (watermarkRgba != null && wmWidth > 0 && wmHeight > 0) {
            val wmBmp = Bitmap.createBitmap(wmWidth, wmHeight, Bitmap.Config.ARGB_8888)
            wmBmp.copyPixelsFromBuffer(ByteBuffer.wrap(watermarkRgba))
            canvas.drawBitmap(
                wmBmp,
                Rect(0, 0, wmWidth, wmHeight),
                Rect(0, 0, cropW, cropH),
                paint
            )
            wmBmp.recycle()
        }

        // 5. Simpan JPEG HD via libjpeg-turbo (~50ms)
        val outFile = File(outputPath)
        FileOutputStream(outFile).use { fos ->
            outBmp.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(70, 100), fos)
            fos.flush()
        }
        outBmp.recycle()

        // Hapus file mentah sementara agar tidak menumpuk di cache
        try { rawFile.delete() } catch (_: Exception) {}

        return outFile.absolutePath
    }

    override fun onDestroy() {
        if (downloadReceiverRegistered) {
            try {
                unregisterReceiver(downloadCompleteReceiver)
            } catch (_: Exception) {}
            downloadReceiverRegistered = false
        }
        super.onDestroy()
    }

    private fun ensureDownloadReceiverRegistered() {
        if (downloadReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(DownloadManager.ACTION_DOWNLOAD_COMPLETE)
            addAction(DownloadManager.ACTION_NOTIFICATION_CLICKED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(downloadCompleteReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(downloadCompleteReceiver, filter)
        }
        downloadReceiverRegistered = true
    }

    private fun requestOrLaunchApkInstaller(file: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            pendingApkPath = file.absolutePath
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(settingsIntent)
        } else {
            launchApkInstaller(file)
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
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
    }
}
