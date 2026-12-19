package com.example.grid_and_timemark

import android.Manifest
import android.annotation.SuppressLint
import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.provider.Settings
import android.util.Size
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.PixelCopy
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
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
import io.flutter.view.TextureRegistry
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
    private var orientationListenerEnabled: Boolean = false
    private var orientationEventListener: OrientationEventListener? = null
    private var lastSnappedOrientationDeg: Int = 0

    // Native Camera2 Ultrawide state (untuk HP yang menyembunyikan lensa ultrawide dari CameraX)
    private var nativeUltraCameraDevice: CameraDevice? = null
    private var nativeUltraCaptureSession: CameraCaptureSession? = null
    private var nativeUltraPreviewBuilder: CaptureRequest.Builder? = null
    private var nativeUltraSurfaceProducer: TextureRegistry.SurfaceProducer? = null
    private var nativeUltraThread: HandlerThread? = null
    private var nativeUltraHandler: Handler? = null
    private var nativeUltraEvStep: Double = 0.1
    private var nativeUltraEvMinIdx: Int = -12
    private var nativeUltraEvMaxIdx: Int = 12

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
                "setOrientationListenerEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setOrientationTrackingEnabled(enabled)
                    result.success(lastSnappedOrientationDeg)
                }
                "detectBackCameraLenses" -> {
                    try {
                        result.success(detectBackCameraLensesNative())
                    } catch (e: Exception) {
                        result.success(emptyMap<String, Any?>())
                    }
                }
                "startNativeUltrawidePreview" -> {
                    val cameraId = call.argument<String>("cameraId")
                    val parentLogicalId = call.argument<String>("parentLogicalId")
                    val usePhysicalRouting = call.argument<Boolean>("usePhysicalRouting") ?: false
                    val flashTorch = call.argument<Boolean>("flashTorch") ?: false
                    if (cameraId.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "cameraId ultrawide kosong", null)
                        return@setMethodCallHandler
                    }
                    startNativeUltrawidePreview(
                        cameraId = cameraId,
                        parentLogicalId = parentLogicalId,
                        usePhysicalRouting = usePhysicalRouting,
                        flashTorch = flashTorch,
                        result = result
                    )
                }
                "stopNativeUltrawidePreview" -> {
                    stopNativeUltrawidePreview()
                    result.success(true)
                }
                "setNativeUltrawideExposure" -> {
                    val ev = call.argument<Double>("ev") ?: 0.0
                    setNativeUltrawideExposure(ev)
                    result.success(true)
                }
                "setNativeUltrawideTorch" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setNativeUltrawideTorch(enabled)
                    result.success(true)
                }
                "captureWindowRegion" -> {
                    val left = call.argument<Int>("left") ?: 0
                    val top = call.argument<Int>("top") ?: 0
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val outputPath = call.argument<String>("outputPath")
                    val quality = call.argument<Int>("quality") ?: 94
                    val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || width <= 0 || height <= 0 || outputPath.isNullOrBlank()) {
                        result.error("UNSUPPORTED", "PixelCopy tidak tersedia atau ukuran tidak valid", null)
                        return@setMethodCallHandler
                    }
                    captureWindowRegionFast(left, top, width, height, outputPath, quality, rotationDegrees, result)
                }
                "burnWatermark" -> {
                    val inputPath = call.argument<String>("inputPath")
                    val watermarkPath = call.argument<String>("watermarkPath")
                    val outputPath = call.argument<String>("outputPath")
                    val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
                    if (inputPath.isNullOrBlank() || watermarkPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Parameter path video/watermark tidak lengkap", null)
                        return@setMethodCallHandler
                    }
                    burnWatermarkOnVideo(inputPath, watermarkPath, outputPath, rotationDegrees, result)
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
                    val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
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
                                quality = quality,
                                rotationDegrees = rotationDegrees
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
        rotationDegrees: Int,
        result: MethodChannel.Result
    ) {
        val inputFile = File(inputPath)
        val wmFile = File(watermarkPath)
        if (!inputFile.exists() || !wmFile.exists()) {
            result.error("FILE_NOT_FOUND", "Video atau file watermark tidak ditemukan", null)
            return
        }

        var rawBitmap = BitmapFactory.decodeFile(wmFile.absolutePath)
        if (rawBitmap == null) {
            result.error("DECODE_ERROR", "Gagal membaca gambar watermark PNG", null)
            return
        }

        val normRot = ((rotationDegrees % 360) + 360) % 360
        if (normRot == 90 || normRot == 180 || normRot == 270) {
            val m = Matrix().apply { postRotate(normRot.toFloat()) }
            val rotated = Bitmap.createBitmap(rawBitmap, 0, 0, rawBitmap.width, rawBitmap.height, m, true)
            if (rotated != rawBitmap) rawBitmap.recycle()
            rawBitmap = rotated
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
        if (orientationListenerEnabled) {
            orientationEventListener?.enable()
        }
        val path = pendingApkPath
        if (path != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && packageManager.canRequestPackageInstalls()) {
            pendingApkPath = null
            val file = File(path)
            if (file.exists()) {
                launchApkInstaller(file)
            }
        }
    }

    override fun onPause() {
        orientationEventListener?.disable()
        stopNativeUltrawidePreview()
        super.onPause()
    }

    private fun setOrientationTrackingEnabled(enabled: Boolean) {
        orientationListenerEnabled = enabled
        if (enabled) {
            if (orientationEventListener == null) {
                orientationEventListener = object : OrientationEventListener(this) {
                    override fun onOrientationChanged(orientation: Int) {
                        if (orientation == ORIENTATION_UNKNOWN) return
                        // Histeresis ±30° di sekitar 0/90/180/270 agar tidak goyang di sudut 45°
                        val nextDeg = when {
                            orientation >= 330 || orientation <= 30 -> 0
                            orientation in 60..120 -> 90
                            orientation in 150..210 -> 180
                            orientation in 240..300 -> 270
                            else -> lastSnappedOrientationDeg
                        }
                        if (nextDeg != lastSnappedOrientationDeg) {
                            lastSnappedOrientationDeg = nextDeg
                            runOnUiThread {
                                videoMethodChannel?.invokeMethod(
                                    "onDeviceOrientationChanged",
                                    mapOf("degrees" to nextDeg)
                                )
                            }
                        }
                    }
                }
            }
            if (orientationEventListener?.canDetectOrientation() == true) {
                orientationEventListener?.enable()
            }
        } else {
            orientationEventListener?.disable()
        }
    }

    private fun detectBackCameraLensesNative(): Map<String, Any?> {
        val cm = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            ?: return emptyMap()

        data class BackCamInfo(
            val id: String,
            val equiv35mm: Float?,
            val minFocal: Float?,
            val minZoom: Float,
            val maxZoom: Float,
            val pixelCount: Long,
            val backwardCompatible: Boolean,
            val inCameraIdList: Boolean,
            val parentLogicalId: String?
        )

        val publicIdSet = cm.cameraIdList.toSet()
        val seenIds = linkedMapOf<String, BackCamInfo>()

        fun inspectCameraId(id: String, inPublicList: Boolean, parentLogical: String?) {
            if (seenIds.containsKey(id)) return
            try {
                val chars = cm.getCameraCharacteristics(id)
                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                if (facing != CameraCharacteristics.LENS_FACING_BACK) return

                val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
                val backwardCompat = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE)

                val focal = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.minOrNull()
                val sensorSize = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                val equiv35 = if (focal != null && sensorSize != null && sensorSize.width > 0f) {
                    (focal * 36.0f) / sensorSize.width
                } else {
                    null
                }

                val pixelRect = chars.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
                val pixelCount = if (pixelRect != null) {
                    pixelRect.width.toLong() * pixelRect.height.toLong()
                } else {
                    0L
                }

                var minZ = 1.0f
                var maxZ = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1.0f
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val range = chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                    if (range != null) {
                        minZ = range.lower
                        maxZ = range.upper
                    }
                }

                seenIds[id] = BackCamInfo(
                    id = id,
                    equiv35mm = equiv35,
                    minFocal = focal,
                    minZoom = minZ,
                    maxZoom = maxZ,
                    pixelCount = pixelCount,
                    backwardCompatible = backwardCompat,
                    inCameraIdList = inPublicList,
                    parentLogicalId = parentLogical
                )

                // Periksa semua physical sub-camera di dalam logical multi-camera (API 28+)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && inPublicList) {
                    for (physId in chars.physicalCameraIds) {
                        if (!seenIds.containsKey(physId)) {
                            inspectCameraId(physId, publicIdSet.contains(physId), id)
                        }
                    }
                }
            } catch (_: Exception) {}
        }

        // 1. Pindai seluruh cameraIdList standar
        for (id in cm.cameraIdList) {
            inspectCameraId(id, inPublicList = true, parentLogical = null)
        }

        // 2. Pindai ID tersembunyi OEM yang sering dipakai Samsung/Xiaomi/Redmi/OPPO/Vivo
        val hiddenCandidates = listOf("2", "3", "4", "5", "6", "20", "21", "22", "50", "51", "52", "60", "61")
        for (hiddenId in hiddenCandidates) {
            if (!seenIds.containsKey(hiddenId)) {
                inspectCameraId(hiddenId, inPublicList = false, parentLogical = null)
            }
        }

        val backCams = seenIds.values.toList()
        if (backCams.isEmpty()) return emptyMap()

        // Pilih lensa utama dari cameraIdList publik: prioritaskan logical multi-camera (<0.95x),
        // lalu ID "0", lalu lensa terdekat ~25mm.
        val publicBacks = backCams.filter { it.inCameraIdList }
        val primary = publicBacks.firstOrNull { it.minZoom < 0.95f && it.backwardCompatible }
            ?: publicBacks.firstOrNull { it.id == "0" && it.backwardCompatible }
            ?: publicBacks.filter { it.backwardCompatible }.minByOrNull {
                kotlin.math.abs((it.equiv35mm ?: 25f) - 25f)
            }
            ?: backCams.first()

        // Cari kandidat ultrawide sejati (panjang fokus jauh lebih lebar dari lensa utama,
        // minimal 3MP agar tidak salah pilih sensor depth 0.3MP / makro 2MP).
        val primaryEquiv = primary.equiv35mm
        val primaryFocal = primary.minFocal

        val ultrawideCandidates = backCams
            .filter { cam ->
                cam.id != primary.id &&
                    cam.backwardCompatible &&
                    (cam.pixelCount == 0L || cam.pixelCount >= 3_000_000L)
            }
            .filter { cam ->
                val widerByEquiv = primaryEquiv != null &&
                    cam.equiv35mm != null &&
                    cam.equiv35mm <= primaryEquiv * 0.78f &&
                    cam.equiv35mm >= 8.0f
                val widerByFocal = primaryEquiv == null &&
                    primaryFocal != null &&
                    cam.minFocal != null &&
                    cam.minFocal <= primaryFocal * 0.78f
                widerByEquiv || widerByFocal
            }

        // Prioritaskan ultrawide yang sudah ada di cameraIdList publik; jika tidak ada, ambil
        // kandidat physical / hidden OEM terlebar untuk jalur Native Camera2!
        val publicUltrawide = ultrawideCandidates
            .filter { it.inCameraIdList }
            .minByOrNull { it.equiv35mm ?: it.minFocal ?: 999f }
        val nativeUltrawide = ultrawideCandidates
            .filter { !it.inCameraIdList }
            .minByOrNull { it.equiv35mm ?: it.minFocal ?: 999f }

        val bestUltra = publicUltrawide ?: nativeUltrawide

        var ultraRatio = 0.6
        if (bestUltra != null) {
            val rawRatio = when {
                primaryEquiv != null && bestUltra.equiv35mm != null && primaryEquiv > 0f ->
                    (bestUltra.equiv35mm / primaryEquiv).toDouble()
                primaryFocal != null && bestUltra.minFocal != null && primaryFocal > 0f ->
                    (bestUltra.minFocal / primaryFocal).toDouble()
                else -> 0.6
            }
            ultraRatio = ((rawRatio.coerceIn(0.45, 0.75) * 10.0).toInt() / 10.0)
                .coerceIn(0.5, 0.7)
        } else if (primary.minZoom < 0.95f) {
            ultraRatio = ((primary.minZoom.toDouble() * 10.0).toInt() / 10.0)
                .coerceIn(0.5, 0.8)
        }

        val ultrawideMode = when {
            primary.minZoom < 0.95f -> "logical_zoom"
            publicUltrawide != null -> "camerax_id"
            nativeUltrawide != null && nativeUltrawide.parentLogicalId != null -> "native_physical"
            nativeUltrawide != null -> "native_direct"
            else -> "none"
        }

        val lensSummary = backCams.joinToString(", ") { c ->
            val mm = c.equiv35mm?.let { "${it.toInt()}mm" } ?: "?"
            val mp = if (c.pixelCount > 0) "${(c.pixelCount / 1_000_000L)}MP" else ""
            val tag = when {
                c.inCameraIdList -> ""
                c.parentLogicalId != null -> "[phys:${c.parentLogicalId}]"
                else -> "[hidden]"
            }
            "ID${c.id}($mm${if (mp.isNotEmpty()) "/$mp" else ""}$tag)"
        }
        val debugSummary = "${Build.MANUFACTURER} ${Build.MODEL} • minZ:${String.format("%.1f", primary.minZoom)} • $ultrawideMode • $lensSummary"

        return mapOf(
            "primaryBackId" to primary.id,
            "ultrawideBackId" to publicUltrawide?.id,
            "nativeUltrawideId" to nativeUltrawide?.id,
            "nativeParentLogicalId" to nativeUltrawide?.parentLogicalId,
            "ultrawideMode" to ultrawideMode,
            "ultrawideZoomRatio" to ultraRatio,
            "logicalMinZoom" to primary.minZoom.toDouble(),
            "hasPhysicalUltrawide" to (bestUltra != null || primary.minZoom < 0.95f),
            "debugSummary" to debugSummary
        )
    }

    @SuppressLint("MissingPermission")
    private fun startNativeUltrawidePreview(
        cameraId: String,
        parentLogicalId: String?,
        usePhysicalRouting: Boolean,
        flashTorch: Boolean,
        result: MethodChannel.Result
    ) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            result.error("NO_PERMISSION", "Izin kamera belum diberikan", null)
            return
        }
        val engine = flutterEngine
        if (engine == null) {
            result.error("NO_ENGINE", "FlutterEngine belum siap", null)
            return
        }
        val cm = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        if (cm == null) {
            result.error("NO_CAMERA_MANAGER", "CameraManager tidak tersedia", null)
            return
        }

        stopNativeUltrawidePreview()

        val thread = HandlerThread("NativeUltrawideCam").apply { start() }
        val handler = Handler(thread.looper)
        nativeUltraThread = thread
        nativeUltraHandler = handler

        val targetOpenId = if (usePhysicalRouting && !parentLogicalId.isNullOrBlank() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            parentLogicalId
        } else {
            cameraId
        }

        try {
            val ultraChars = cm.getCameraCharacteristics(cameraId)
            val sensorOrientation = ultraChars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
            val map = ultraChars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val sizes = map?.getOutputSizes(SurfaceTexture::class.java)?.toList() ?: emptyList()

            // Pilih resolusi preview 4:3 paling tajam hingga 1920x1440 (bidang pandang penuh 4:3)
            val bestSize = sizes
                .filter { it.width <= 1920 && it.height <= 1440 && it.width >= 640 && it.height >= 480 }
                .sortedWith(
                    compareBy<Size> { kotlin.math.abs((it.width.toDouble() / it.height.toDouble()) - (4.0 / 3.0)) > 0.08 }
                        .thenByDescending { it.width * it.height }
                )
                .firstOrNull()
                ?: sizes.maxByOrNull { it.width * it.height }
                ?: Size(1440, 1080)

            // Baca rentang exposure compensation (EV) lensa ultrawide
            val aeRange = ultraChars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
            val aeStep = ultraChars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
            nativeUltraEvMinIdx = aeRange?.lower ?: -12
            nativeUltraEvMaxIdx = aeRange?.upper ?: 12
            nativeUltraEvStep = aeStep?.toDouble()?.takeIf { it > 0.0 } ?: 0.1667

            val producer = engine.renderer.createSurfaceProducer()
            producer.setSize(bestSize.width, bestSize.height)
            nativeUltraSurfaceProducer = producer
            val surface: Surface = producer.surface
            val handlesRotation = producer.handlesCropAndRotation()

            var replied = false
            fun replyError(code: String, msg: String) {
                if (replied) return
                replied = true
                stopNativeUltrawidePreview()
                runOnUiThread { result.error(code, msg, null) }
            }
            fun replySuccess() {
                if (replied) return
                replied = true
                runOnUiThread {
                    result.success(
                        mapOf(
                            "textureId" to producer.id(),
                            "width" to bestSize.width,
                            "height" to bestSize.height,
                            "sensorOrientation" to sensorOrientation,
                            "handlesCropAndRotation" to handlesRotation,
                            "minEv" to (nativeUltraEvMinIdx * nativeUltraEvStep),
                            "maxEv" to (nativeUltraEvMaxIdx * nativeUltraEvStep),
                            "stepEv" to nativeUltraEvStep
                        )
                    )
                }
            }

            cm.openCamera(targetOpenId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    nativeUltraCameraDevice = camera
                    try {
                        val reqBuilder = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                            addTarget(surface)
                            set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                            set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                            set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                            if (flashTorch) {
                                set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_TORCH)
                            }
                        }
                        nativeUltraPreviewBuilder = reqBuilder

                        val sessionCallback = object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                nativeUltraCaptureSession = session
                                try {
                                    session.setRepeatingRequest(reqBuilder.build(), null, handler)
                                    replySuccess()
                                } catch (e: Exception) {
                                    replyError("PREVIEW_START_ERROR", e.message ?: "Gagal memulai preview ultrawide")
                                }
                            }

                            override fun onConfigureFailed(session: CameraCaptureSession) {
                                replyError("SESSION_CONFIG_FAILED", "Gagal mengonfigurasi sesi ultrawide ($cameraId)")
                            }
                        }

                        if (usePhysicalRouting && !parentLogicalId.isNullOrBlank() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            val outConfig = OutputConfiguration(surface).apply {
                                setPhysicalCameraId(cameraId)
                            }
                            val sessionConfig = SessionConfiguration(
                                SessionConfiguration.SESSION_REGULAR,
                                listOf(outConfig),
                                { cmd -> handler.post(cmd) },
                                sessionCallback
                            )
                            camera.createCaptureSession(sessionConfig)
                        } else {
                            @Suppress("DEPRECATION")
                            camera.createCaptureSession(listOf(surface), sessionCallback, handler)
                        }
                    } catch (e: Exception) {
                        replyError("SESSION_ERROR", e.message ?: "Gagal membuat sesi kamera ultrawide")
                    }
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    if (nativeUltraCameraDevice == camera) {
                        nativeUltraCameraDevice = null
                    }
                    replyError("CAMERA_DISCONNECTED", "Kamera ultrawide terputus")
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    if (nativeUltraCameraDevice == camera) {
                        nativeUltraCameraDevice = null
                    }
                    replyError("CAMERA_OPEN_ERROR", "Gagal membuka kamera ultrawide (code=$error)")
                }
            }, handler)
        } catch (e: Exception) {
            stopNativeUltrawidePreview()
            result.error("ULTRAWIDE_INIT_ERROR", e.message ?: "Gagal menginisialisasi lensa ultrawide", null)
        }
    }

    private fun setNativeUltrawideExposure(ev: Double) {
        val session = nativeUltraCaptureSession ?: return
        val builder = nativeUltraPreviewBuilder ?: return
        val handler = nativeUltraHandler ?: return
        val idx = (ev / nativeUltraEvStep).toInt().coerceIn(nativeUltraEvMinIdx, nativeUltraEvMaxIdx)
        try {
            builder.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, idx)
            session.setRepeatingRequest(builder.build(), null, handler)
        } catch (_: Exception) {}
    }

    private fun setNativeUltrawideTorch(enabled: Boolean) {
        val session = nativeUltraCaptureSession ?: return
        val builder = nativeUltraPreviewBuilder ?: return
        val handler = nativeUltraHandler ?: return
        try {
            builder.set(
                CaptureRequest.FLASH_MODE,
                if (enabled) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF
            )
            session.setRepeatingRequest(builder.build(), null, handler)
        } catch (_: Exception) {}
    }

    private fun stopNativeUltrawidePreview() {
        try { nativeUltraCaptureSession?.close() } catch (_: Exception) {}
        nativeUltraCaptureSession = null
        nativeUltraPreviewBuilder = null
        try { nativeUltraCameraDevice?.close() } catch (_: Exception) {}
        nativeUltraCameraDevice = null
        try { nativeUltraSurfaceProducer?.release() } catch (_: Exception) {}
        nativeUltraSurfaceProducer = null
        try {
            nativeUltraThread?.quitSafely()
        } catch (_: Exception) {}
        nativeUltraThread = null
        nativeUltraHandler = null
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
        rotationDegrees: Int,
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
                        val normRot = ((rotationDegrees % 360) + 360) % 360
                        val finalBmp = if (normRot == 90 || normRot == 180 || normRot == 270) {
                            val rotMatrix = Matrix().apply { postRotate(normRot.toFloat()) }
                            val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, rotMatrix, true)
                            if (rotated != bmp) bmp.recycle()
                            rotated
                        } else {
                            bmp
                        }

                        val outFile = File(outputPath)
                        FileOutputStream(outFile).use { fos ->
                            finalBmp.compress(
                                Bitmap.CompressFormat.JPEG,
                                quality.coerceIn(75, 100),
                                fos
                            )
                            fos.flush()
                        }
                        finalBmp.recycle()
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
        quality: Int,
        rotationDegrees: Int = 0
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

        // 2b. Pastikan orientasi hasil foto mengikuti rotasi HP (Landscape 90/270 atau Upside-down 180)
        val normRot = ((rotationDegrees % 360) + 360) % 360
        val isLandscapeTarget = normRot == 90 || normRot == 270
        if (isLandscapeTarget && photoBmp.width < photoBmp.height) {
            val rotM = Matrix().apply { postRotate(normRot.toFloat()) }
            val rotated = Bitmap.createBitmap(photoBmp, 0, 0, photoBmp.width, photoBmp.height, rotM, true)
            if (rotated != photoBmp) photoBmp.recycle()
            photoBmp = rotated
        } else if (normRot == 180) {
            val rotM = Matrix().apply { postRotate(180f) }
            val rotated = Bitmap.createBitmap(photoBmp, 0, 0, photoBmp.width, photoBmp.height, rotM, true)
            if (rotated != photoBmp) photoBmp.recycle()
            photoBmp = rotated
        }

        // 3. Center-crop tepat ke rasio viewfinder (4:3, 16:9, 1:1, atau Full — 100% anti-gepeng)
        val rawSafeRatio = targetAspectRatio.coerceIn(0.3, 3.0)
        val safeRatio = if (isLandscapeTarget && rawSafeRatio < 1.0) {
            (1.0 / rawSafeRatio).coerceIn(0.3, 3.0)
        } else {
            rawSafeRatio
        }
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
            var wmBmp = Bitmap.createBitmap(wmWidth, wmHeight, Bitmap.Config.ARGB_8888)
            wmBmp.copyPixelsFromBuffer(ByteBuffer.wrap(watermarkRgba))
            if (normRot == 90 || normRot == 180 || normRot == 270) {
                val wmRot = Matrix().apply { postRotate(normRot.toFloat()) }
                val rotatedWm = Bitmap.createBitmap(wmBmp, 0, 0, wmBmp.width, wmBmp.height, wmRot, true)
                if (rotatedWm != wmBmp) wmBmp.recycle()
                wmBmp = rotatedWm
            }
            canvas.drawBitmap(
                wmBmp,
                Rect(0, 0, wmBmp.width, wmBmp.height),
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
        orientationEventListener?.disable()
        orientationEventListener = null
        stopNativeUltrawidePreview()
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
