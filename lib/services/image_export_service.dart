import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

class ImageExportService {
  static const MethodChannel _nativeMediaChannel =
      MethodChannel('id.tim.grid_and_timemark/video_watermark');
  /// Mengambil snapshot [ui.Image] beresolusi HD+ / 2K dari [RepaintBoundary].
  /// Cepat (~100ms) sehingga preview kamera bisa langsung cair kembali tanpa freeze.
  static Future<ui.Image> captureBoundaryImage({
    required GlobalKey boundaryKey,
    double? pixelRatio,
  }) async {
    final boundaryContext = boundaryKey.currentContext;
    if (boundaryContext == null) {
      throw Exception('Render boundary belum siap.');
    }

    final boundary =
        boundaryContext.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('Gagal menemukan objek RenderRepaintBoundary.');
    }

    // Target resolusi ekspor HD+ / 2K (sisi pendek ~1600px, sisi panjang maks 2560px):
    // lebih tajam dari Full HD 1080p & WhatsApp HD, sekaligus 2.5x lebih cepat di-encode!
    final boundaryWidth = boundary.size.width;
    final boundaryHeight = boundary.size.height;
    final shortSide =
        boundaryWidth < boundaryHeight ? boundaryWidth : boundaryHeight;
    final longSide =
        boundaryWidth > boundaryHeight ? boundaryWidth : boundaryHeight;

    double computedRatio = 3.5;
    if (shortSide > 0 && longSide > 0) {
      final byShort = 1600.0 / shortSide;
      final byLong = 2560.0 / longSide;
      computedRatio = (byShort < byLong ? byShort : byLong).clamp(2.5, 5.0);
    }
    final double targetRatio = pixelRatio ?? computedRatio;

    // Fallback bertahap jika GPU HP tertentu punya batas tekstur ketat
    ui.Image? image;
    final ratiosToTry = <double>{
      targetRatio,
      4.0,
      3.5,
      3.0,
      2.5,
      2.0,
      1.5,
      1.0,
    }.toList();
    for (final ratio in ratiosToTry) {
      try {
        image = await boundary.toImage(pixelRatio: ratio);
        break;
      } catch (_) {
        // Lanjut ke rasio berikutnya jika gagal
      }
    }

    if (image == null) {
      throw Exception('Memori perangkat penuh saat merender gambar.');
    }
    return image;
  }

  /// Menyimpan [ui.Image] ke galeri (bisa dijalankan di background setelah kamera cair).
  /// Di Android menggunakan kompresi JPEG native (libjpeg-turbo ~60ms, 10x lebih cepat dari PNG)
  /// agar foto langsung masuk galeri tanpa delay.
  static Future<String> saveUiImageToGallery({
    required ui.Image image,
    required String filePrefix,
  }) async {
    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          throw Exception('Izin penyimpanan ke galeri ditolak.');
        }
      }

      final Directory tempDir = await getTemporaryDirectory();
      final String timestamp = DateTime.now().millisecondsSinceEpoch.toString();

      // Jalur cepat Android: rawRgba -> native Bitmap.compress(JPEG, 93) di background thread
      if (Platform.isAndroid) {
        try {
          final ByteData? rgba =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (rgba != null) {
            final String jpgPath = '${tempDir.path}/${filePrefix}_$timestamp.jpg';
            final encoded = await _nativeMediaChannel.invokeMethod<String>(
              'encodeJpeg',
              {
                'rgba': rgba.buffer.asUint8List(),
                'width': image.width,
                'height': image.height,
                'outputPath': jpgPath,
                'quality': 93,
              },
            );
            if (encoded != null && File(encoded).existsSync()) {
              await Gal.putImage(encoded, album: 'Grid & TimeMark');
              return encoded;
            }
          }
        } catch (_) {
          // Fallback ke PNG jika jalur native gagal
        }
      }

      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('Gagal mengonversi gambar ke format PNG.');
      }

      final Uint8List pngBytes = byteData.buffer.asUint8List();
      final String filePath = '${tempDir.path}/${filePrefix}_$timestamp.png';

      final File file = File(filePath);
      await file.writeAsBytes(pngBytes, flush: true);

      await Gal.putImage(file.path, album: 'Grid & TimeMark');
      return file.path;
    } finally {
      image.dispose();
    }
  }

  /// Merender widget di dalam [RepaintBoundary] menjadi file PNG beresolusi HD+ / 2K
  /// dan menyimpannya ke Galeri.
  static Future<String> captureAndSaveToGallery({
    required GlobalKey boundaryKey,
    required String filePrefix,
    double? pixelRatio,
  }) async {
    final image = await captureBoundaryImage(
      boundaryKey: boundaryKey,
      pixelRatio: pixelRatio,
    );
    return saveUiImageToGallery(image: image, filePrefix: filePrefix);
  }
}
