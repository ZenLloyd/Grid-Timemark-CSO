import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const String kCurrentAppVersion = '1.2.2';
const int kCurrentBuildNumber = 13;
const bool kIsStoreBuild =
    bool.fromEnvironment('STORE_BUILD', defaultValue: false);

const String kVersionJsonUrl =
    'https://raw.githubusercontent.com/ZenLloyd/Grid-Timemark-CSO/main/version.json';
const String kDefaultApkDownloadUrl =
    'https://github.com/ZenLloyd/Grid-Timemark-CSO/releases/download/latest/Grid_TimeMark_alpha.apk';
const String kFallbackApkDownloadUrl =
    'https://raw.githubusercontent.com/ZenLloyd/Grid-Timemark-CSO/main/Grid_TimeMark_alpha.apk';

class UpdateChangelogItem {
  final String title;
  final String description;

  const UpdateChangelogItem({
    required this.title,
    required this.description,
  });

  factory UpdateChangelogItem.fromJson(Map<String, dynamic> json) {
    return UpdateChangelogItem(
      title: (json['title'] as String?)?.trim() ?? 'Pembaruan',
      description: (json['description'] as String?)?.trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'description': description,
      };
}

class AppUpdateInfo {
  final String latestVersion;
  final int latestBuildNumber;
  final String apkUrl;
  final String releaseDate;
  final bool forceUpdate;
  final List<UpdateChangelogItem> changelog;

  const AppUpdateInfo({
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.apkUrl,
    this.releaseDate = '',
    this.forceUpdate = false,
    required this.changelog,
  });

  bool get isUpdateAvailable {
    if (latestBuildNumber > kCurrentBuildNumber) return true;
    return compareSemver(latestVersion, kCurrentAppVersion) > 0;
  }

  static int compareSemver(String a, String b) {
    final cleanA = a.replaceAll(RegExp(r'[^0-9.]'), '');
    final cleanB = b.replaceAll(RegExp(r'[^0-9.]'), '');
    final partsA =
        cleanA.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final partsB =
        cleanB.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final maxLen =
        partsA.length > partsB.length ? partsA.length : partsB.length;
    for (int i = 0; i < maxLen; i++) {
      final va = i < partsA.length ? partsA[i] : 0;
      final vb = i < partsB.length ? partsB[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    final rawList = json['changelog'];
    final List<UpdateChangelogItem> parsedChangelog = [];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          parsedChangelog.add(UpdateChangelogItem.fromJson(item));
        } else if (item is String && item.trim().isNotEmpty) {
          parsedChangelog.add(
            UpdateChangelogItem(title: item.trim(), description: ''),
          );
        }
      }
    }

    return AppUpdateInfo(
      latestVersion:
          (json['version'] as String?)?.trim() ?? kCurrentAppVersion,
      latestBuildNumber:
          (json['buildNumber'] as num?)?.toInt() ?? kCurrentBuildNumber,
      apkUrl: (json['apkUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['apkUrl'] as String).trim()
          : kDefaultApkDownloadUrl,
      releaseDate: (json['releaseDate'] as String?)?.trim() ?? '',
      forceUpdate: (json['forceUpdate'] as bool?) ?? false,
      changelog: parsedChangelog,
    );
  }
}

class AppUpdateService {
  static const MethodChannel _channel =
      MethodChannel('id.tim.grid_and_timemark/updater');

  /// Memeriksa version.json terbaru dari GitHub repository (dengan 1x retry
  /// otomatis agar tetap terdeteksi saat jaringan seluler baru aktif).
  static Future<AppUpdateInfo?> checkForUpdate({
    Duration timeout = const Duration(seconds: 12),
    int maxAttempts = 2,
  }) async {
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      final client = HttpClient()..connectionTimeout = timeout;
      try {
        final uri = Uri.parse(
          '$kVersionJsonUrl?t=${DateTime.now().millisecondsSinceEpoch}',
        );
        final request = await client.getUrl(uri).timeout(timeout);
        request.headers
            .set(HttpHeaders.cacheControlHeader, 'no-cache, no-store');
        request.headers.set(HttpHeaders.pragmaHeader, 'no-cache');
        final response = await request.close().timeout(timeout);
        if (response.statusCode != 200) {
          if (attempt < maxAttempts) {
            await Future.delayed(const Duration(milliseconds: 1200));
            continue;
          }
          return null;
        }
        final body =
            await response.transform(utf8.decoder).join().timeout(timeout);
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          return AppUpdateInfo.fromJson(decoded);
        }
        return null;
      } catch (e) {
        debugPrint('Gagal memeriksa update (attempt $attempt): $e');
        if (attempt < maxAttempts) {
          await Future.delayed(const Duration(milliseconds: 1200));
        }
      } finally {
        client.close();
      }
    }
    return null;
  }

  /// Mengonversi URL `github.com/{owner}/{repo}/raw/{branch}/{path}` menjadi URL
  /// CDN langsung `raw.githubusercontent.com/...` agar lebih cepat, tanpa redirect berantai,
  /// dan selalu menyertakan Content-Length yang akurat.
  static String _normalizeDirectApkUrl(String url) {
    final trimmed = url.trim();
    final match = RegExp(r'^https://github\.com/([^/]+)/([^/]+)/raw/(.+)$')
        .firstMatch(trimmed);
    if (match != null) {
      return 'https://raw.githubusercontent.com/${match.group(1)}/${match.group(2)}/${match.group(3)}';
    }
    return trimmed;
  }

  /// Mengunduh file APK pembaruan langsung di dalam aplikasi dengan:
  /// - Auto-resume HTTP Range (`206 Partial Content`) hingga 6x jika koneksi seluler putus tengah jalan.
  /// - Timeout anti-macet 20 detik per paket agar tidak pernah muter selamanya.
  /// - Mirror cadangan otomatis jika server utama gagal diakses.
  static Future<String> downloadApk({
    required String url,
    required void Function(int receivedBytes, int totalBytes) onProgress,
    bool Function()? isCancelled,
  }) async {
    final primaryUrl = _normalizeDirectApkUrl(url);
    final List<String> candidateUrls = [
      primaryUrl,
      if (primaryUrl != kDefaultApkDownloadUrl) kDefaultApkDownloadUrl,
      if (primaryUrl != kFallbackApkDownloadUrl) kFallbackApkDownloadUrl,
    ];

    Object? lastError;
    for (final candidateUrl in candidateUrls) {
      if (isCancelled != null && isCancelled()) {
        throw Exception('Unduhan dibatalkan');
      }
      try {
        return await _downloadApkWithResume(
          url: candidateUrl,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      } catch (e) {
        if (isCancelled != null && isCancelled()) {
          rethrow;
        }
        lastError = e;
        debugPrint('Mirror gagal ($candidateUrl): $e');
      }
    }

    throw lastError ?? Exception('Gagal mengunduh pembaruan');
  }

  static Future<String> _downloadApkWithResume({
    required String url,
    required void Function(int receivedBytes, int totalBytes) onProgress,
    bool Function()? isCancelled,
  }) async {
    const int maxAttempts = 6;
    final tempDir = await getTemporaryDirectory();
    final outFile = File('${tempDir.path}/Grid_TimeMark_update.apk');
    if (await outFile.exists()) {
      await outFile.delete();
    }

    int receivedBytes = 0;
    int totalBytes = -1;
    Object? lastError;

    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      if (isCancelled != null && isCancelled()) {
        if (await outFile.exists()) await outFile.delete();
        throw Exception('Unduhan dibatalkan');
      }

      // Selalu sinkronkan offset resume dengan ukuran aktual file di disk
      // agar tidak pernah ada byte terpotong atau duplikat.
      receivedBytes = await outFile.exists() ? await outFile.length() : 0;

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 18)
        ..idleTimeout = const Duration(seconds: 22);
      IOSink? sink;
      bool fatalHttpStatus = false;
      try {
        final uri = Uri.parse(url);
        final request =
            await client.getUrl(uri).timeout(const Duration(seconds: 20));
        request.followRedirects = true;
        request.maxRedirects = 8;
        request.headers
            .set(HttpHeaders.userAgentHeader, 'GridTimeMark-Updater/1.2');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (receivedBytes > 0) {
          request.headers
              .set(HttpHeaders.rangeHeader, 'bytes=$receivedBytes-');
        }

        final response =
            await request.close().timeout(const Duration(seconds: 20));

        if (response.statusCode == 206) {
          // Server mendukung HTTP Range resume — lanjutkan append dari byte terakhir!
          if (totalBytes <= 0) {
            final contentRange =
                response.headers.value(HttpHeaders.contentRangeHeader);
            final totalMatch =
                RegExp(r'/(\d+)$').firstMatch(contentRange ?? '');
            if (totalMatch != null) {
              totalBytes = int.tryParse(totalMatch.group(1)!) ?? -1;
            } else if (response.contentLength > 0) {
              totalBytes = receivedBytes + response.contentLength;
            }
          }
          sink = outFile.openWrite(mode: FileMode.append);
        } else if (response.statusCode == 200) {
          // Server mengirim ulang penuh dari byte 0
          receivedBytes = 0;
          totalBytes = response.contentLength;
          sink = outFile.openWrite(mode: FileMode.write);
        } else if (response.statusCode == 416 &&
            totalBytes > 0 &&
            receivedBytes >= totalBytes) {
          // File sudah selesai 100% pada percobaan sebelumnya
          break;
        } else {
          if (response.statusCode == 404 || response.statusCode == 403) {
            fatalHttpStatus = true;
          }
          throw HttpException(
            'Server menolak unduhan (HTTP ${response.statusCode})',
          );
        }

        final fileSink = sink;
        await for (final chunk
            in response.timeout(const Duration(seconds: 20))) {
          if (isCancelled != null && isCancelled()) {
            await fileSink.close();
            sink = null;
            if (await outFile.exists()) await outFile.delete();
            throw Exception('Unduhan dibatalkan');
          }
          fileSink.add(chunk);
          receivedBytes += chunk.length;
          onProgress(receivedBytes, totalBytes);
        }

        await fileSink.flush();
        await fileSink.close();
        sink = null;

        if (totalBytes <= 0 || receivedBytes >= totalBytes) {
          break;
        }
        lastError = HttpException(
          'Unduhan terputus di ${(receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
        );
      } catch (e) {
        if (isCancelled != null && isCancelled()) {
          rethrow;
        }
        lastError = e;
        debugPrint('Attempt $attempt gagal di $receivedBytes bytes: $e');
        if (fatalHttpStatus) {
          break;
        }
        if (attempt < maxAttempts) {
          await Future.delayed(Duration(milliseconds: 700 * attempt));
        }
      } finally {
        try {
          await sink?.flush();
          await sink?.close();
        } catch (_) {}
        client.close(force: true);
      }
    }

    if (!await outFile.exists()) {
      throw lastError ?? Exception('Gagal mengunduh file APK');
    }

    final stat = await outFile.stat();
    if (stat.size < 1024 * 100) {
      throw lastError ??
          Exception('File APK yang diunduh terlalu kecil atau korup');
    }
    if (totalBytes > 0 && stat.size < totalBytes) {
      throw lastError ??
          Exception(
            'Unduhan terputus (${(stat.size / (1024 * 1024)).toStringAsFixed(1)} / ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB). Silakan coba lagi.',
          );
    }

    return outFile.path;
  }

  /// Membuka link APK langsung di Browser HP sebagai jalur cadangan 100% aman.
  static Future<void> openInBrowser(String url) async {
    final directUrl = _normalizeDirectApkUrl(url);
    await _channel.invokeMethod('openUrl', {'url': directUrl});
  }

  /// Memulai unduhan APK di latar belakang via Android DownloadManager
  /// (muncul di bar notifikasi slide ke bawah & otomatis buka installer saat selesai).
  static Future<Map<String, dynamic>?> startBackgroundDownload({
    required String url,
    required String version,
  }) async {
    if (!Platform.isAndroid) return null;
    final directUrl = _normalizeDirectApkUrl(url);
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'startBackgroundDownload',
      {
        'url': directUrl,
        'title': 'Grid & TimeMark v$version',
        'description': 'Mengunduh pembaruan aplikasi...',
        'fileName': 'Grid_TimeMark_v$version.apk',
      },
    );
    return res;
  }

  /// Membaca status & progress unduhan latar belakang Android DownloadManager.
  static Future<Map<String, dynamic>?> getBackgroundDownloadProgress(
    int downloadId,
  ) async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMapMethod<String, dynamic>(
      'getDownloadProgress',
      {'downloadId': downloadId},
    );
  }

  /// Membatalkan unduhan latar belakang Android DownloadManager.
  static Future<void> cancelBackgroundDownload(int downloadId) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod(
      'cancelBackgroundDownload',
      {'downloadId': downloadId},
    );
  }

  /// Memicu Android Package Installer untuk memasang file APK yang sudah diunduh.
  static Future<String> installApk(String filePath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Auto-install APK hanya didukung di Android');
    }
    final res = await _channel.invokeMethod<String>(
      'installApk',
      {'filePath': filePath},
    );
    return res ?? 'UNKNOWN';
  }
}
