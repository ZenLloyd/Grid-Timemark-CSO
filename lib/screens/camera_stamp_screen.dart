import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../main.dart';
import '../services/image_export_service.dart';
import '../services/location_service.dart';
import '../services/app_settings_service.dart';
import '../services/photo_code_service.dart';
import '../theme/app_theme.dart';
import '../widgets/camera_zoom_wheel.dart';

/// Model Catatan Tambahan ("Judul" & "Konten" persis video Timemark)
class TimemarkNoteItem {
  final String title;
  final String content;

  const TimemarkNoteItem({
    required this.title,
    required this.content,
  });
}

/// Model Templat Watermark (Simpel & Bersih mengikuti gaya Truth Camera)
class TimemarkTemplateSpec {
  final String id;
  final String name;
  final String defaultTitle;
  final IconData icon;
  final Color accentColor;
  final String description;

  const TimemarkTemplateSpec({
    required this.id,
    required this.name,
    required this.defaultTitle,
    required this.icon,
    required this.accentColor,
    required this.description,
  });
}

const List<TimemarkTemplateSpec> kTimemarkTemplates = [
  TimemarkTemplateSpec(
    id: 'catatan_lapangan',
    name: 'Catatan Lapangan',
    defaultTitle: '',
    icon: Icons.notes_rounded,
    accentColor: Color(0xFF14B8A6),
    description: 'Simpel: Waktu, Tanggal, Lokasi & Koordinat',
  ),
  TimemarkTemplateSpec(
    id: 'absen_masuk',
    name: 'Absen Masuk',
    defaultTitle: 'Absen Masuk',
    icon: Icons.login_rounded,
    accentColor: Color(0xFF14B8A6),
    description: 'Judul Absen Masuk + Waktu, Tanggal & Lokasi',
  ),
  TimemarkTemplateSpec(
    id: 'absen_pulang',
    name: 'Absen Pulang',
    defaultTitle: 'Absen Pulang',
    icon: Icons.logout_rounded,
    accentColor: Color(0xFF0EA5E9),
    description: 'Judul Absen Pulang + Waktu, Tanggal & Lokasi',
  ),
  TimemarkTemplateSpec(
    id: 'watermark_tengah',
    name: 'Watermark Tengah',
    defaultTitle: '',
    icon: Icons.center_focus_strong_rounded,
    accentColor: Color(0xFF14B8A6),
    description: 'Jam besar di tengah + Tanggal & Lokasi',
  ),
  TimemarkTemplateSpec(
    id: 'lanskap',
    name: 'Lanskap & Kebersihan',
    defaultTitle: 'Lanskap & Kebersihan',
    icon: Icons.eco_outlined,
    accentColor: Color(0xFF10B981),
    description: 'Header Lanskap + Waktu, Lokasi, Petugas & Catatan',
  ),
  TimemarkTemplateSpec(
    id: 'patroli',
    name: 'Patroli Keamanan',
    defaultTitle: 'Patroli Keamanan',
    icon: Icons.shield_outlined,
    accentColor: Color(0xFF2563EB),
    description: 'Header Patroli + Waktu, Lokasi, Petugas & Catatan',
  ),
  TimemarkTemplateSpec(
    id: 'inspeksi',
    name: 'Inspeksi Properti',
    defaultTitle: 'Inspeksi Properti',
    icon: Icons.home_work_outlined,
    accentColor: Color(0xFFF59E0B),
    description: 'Header Inspeksi + Waktu, Lokasi, Pemeriksa & Catatan',
  ),
  TimemarkTemplateSpec(
    id: 'serah_terima',
    name: 'Serah Terima',
    defaultTitle: 'Serah Terima',
    icon: Icons.assignment_turned_in_outlined,
    accentColor: Color(0xFF8B5CF6),
    description: 'Header Serah Terima + Waktu, Alamat & Catatan',
  ),
];

const List<Color> kWatermarkFontColors = [
  Colors.white,
  Color(0xFF0F172A),
  Color(0xFFFACC15),
  Color(0xFF38BDF8),
  Color(0xFF34D399),
  Color(0xFFF87171),
];

class CameraAspectOption {
  final String id;
  final String label;
  final double? ratio; // width / height, null = Full

  const CameraAspectOption(this.id, this.label, this.ratio);
}

const List<CameraAspectOption> kCameraAspectOptions = [
  CameraAspectOption('4:3', '4:3', 3 / 4),
  CameraAspectOption('16:9', '16:9', 9 / 16),
  CameraAspectOption('1:1', '1:1', 1.0),
  CameraAspectOption('full', 'Full', null),
];

enum TimemarkBottomMode { foto, video }

class CameraStampScreen extends StatefulWidget {
  const CameraStampScreen({super.key});

  @override
  State<CameraStampScreen> createState() => _CameraStampScreenState();
}

class _CameraStampScreenState extends State<CameraStampScreen>
    with WidgetsBindingObserver {
  final GlobalKey _stampBoundaryKey = GlobalKey();
  final GlobalKey _watermarkOnlyBoundaryKey = GlobalKey();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final ImagePicker _picker = ImagePicker();
  static const MethodChannel _videoWatermarkChannel =
      MethodChannel('id.tim.grid_and_timemark/video_watermark');
  ImageProvider? _capturedFreezeProvider;
  final Map<String, Uint8List?> _videoThumbCache = {};

  bool _isVideoPath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') || lower.endsWith('.mov');
  }

  String get _codeLabel =>
      _bottomMode == TimemarkBottomMode.video ? 'Kode Video' : 'Kode Foto';

  Future<Uint8List?> _getVideoThumbnail(String videoPath) async {
    if (_videoThumbCache.containsKey(videoPath)) {
      return _videoThumbCache[videoPath];
    }
    if (!Platform.isAndroid) return null;
    try {
      final bytes = await _videoWatermarkChannel.invokeMethod<Uint8List>(
        'getVideoThumbnail',
        {'videoPath': videoPath},
      );
      _videoThumbCache[videoPath] = bytes;
      return bytes;
    } catch (_) {
      _videoThumbCache[videoPath] = null;
      return null;
    }
  }

  Future<void> _openVideoFile(String videoPath) async {
    try {
      await _videoWatermarkChannel.invokeMethod('openVideo', {
        'videoPath': videoPath,
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memutar video: $e')),
      );
    }
  }

  CameraController? _cameraController;
  int _selectedCameraIndex = 0;
  FlashMode _flashMode = FlashMode.off;
  bool _showFlashBar = false;
  bool _showRatioBar = false;
  String _aspectRatioId = 'full';

  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  // Zoom state dinamis mengikuti hardware kamera bawaan HP (Ultrawide 0.5x/0.6x, 1x, 2x, Tele 3x/5x/10x..maxZoom)
  double _currentZoom = 1.0;
  final ValueNotifier<double> _zoomNotifier = ValueNotifier<double>(1.0);
  bool _isApplyingHardwareZoom = false;
  double? _pendingHardwareZoom;
  double _baseScaleZoom = 1.0;
  double _minAvailableZoom = 1.0;
  double _maxAvailableZoom = 8.0;
  double _logicalHardwareMinZoom = 1.0;
  double _ultrawideDisplayZoom = 0.6;
  bool _hasUltrawideBackLens = false;
  bool _needsPresetFallbackForUltrawide = false;
  bool _isUsingUltrawidePresetFallback = false;
  String? _nativeUltrawideCameraId;
  String? _nativeUltrawideParentLogicalId;
  bool _nativeUltrawideUsePhysicalRouting = false;
  bool _isNativeUltrawideActive = false;
  bool _isSwitchingUltrawide = false;
  int? _nativeUltrawideTextureId;
  double _nativeUltrawidePreviewW = 1440;
  double _nativeUltrawidePreviewH = 1080;
  int _nativeUltrawideSensorOrientation = 90;
  bool _nativeUltrawideHandlesRotation = false;
  Map<String, dynamic>? _cachedLensInfo;
  int? _ultrawideCameraIndex;
  int _primaryBackCameraIndex = 0;
  bool _isUsingSecondaryUltrawideLens = false;
  bool _showZoomWheel = false;
  Timer? _zoomWheelAutoHideTimer;
  DateTime? _lastViewfinderTapTime;
  bool _showShutterFlash = false;
  bool _hideUiForInstantCapture = false;

  // Orientasi fisik perangkat (0, 90, 180, 270) dari sensor gravitasi native Android
  // sehingga watermark & hasil foto otomatis miring (landscape) walau Auto-Rotate HP mati!
  int _deviceOrientationDeg = 0;

  // Tap-to-focus + Pengatur Kecerahan (Exposure Compensation / EV) gaya kamera bawaan
  double _minExposureOffset = -2.0;
  double _maxExposureOffset = 2.0;
  double _exposureStepSize = 0.1;
  double _currentExposureOffset = 0.0;
  double _currentExposureNorm = 0.5; // 0.0 = gelap, 0.5 = netral (0 EV), 1.0 = terang
  final ValueNotifier<double> _exposureUiNotifier = ValueNotifier<double>(0.5);
  final ValueNotifier<bool> _isDraggingExposureNotifier =
      ValueNotifier<bool>(false);
  DateTime? _lastExposureDispatchTime;
  Timer? _exposureThrottleTimer;
  double? _pendingHardwareExposure;
  Offset? _focusPointLocal;
  int _focusTapSeq = 0;
  bool _showFocusExposureOverlay = false;
  bool _isDraggingExposure = false;
  double _dragStartNorm = 0.5;
  double _dragStartY = 0.0;
  Timer? _focusOverlayHideTimer;

  bool _isRecordingVideo = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;

  // Template & Komponen Watermark (Simpel gaya Truth Camera)
  String _activeTemplateId = 'catatan_lapangan';
  Color _accentColor = const Color(0xFF14B8A6);
  bool _showSubject = false;
  String _subjectText = '';
  bool _showDate = true;
  double _watermarkOpacity = 1.0;
  double _watermarkScale = 1.0;
  Color _watermarkFontColor = Colors.white;

  // Semua isian identitas dikosongkan: sepenuhnya diisi oleh pengguna.
  // Aplikasi hanya menyediakan data nyata: waktu, lokasi, peta, ketinggian, kode foto.
  bool _showLogo = false;
  File? _logoFile;
  bool _showCompany = false;
  String _companyName = '';
  bool _showOfficerName = false;
  String _officerName = '';
  bool _showBusinessCard = false;
  String _businessCardRole = '';
  bool _showTime = true;
  bool _showAddress = true;
  String _addressText = 'Mencari lokasi GPS...';
  bool _showMiniMap = false;
  bool _showCoordinates = true;
  String _coordinatesText = 'Menunggu sinyal GPS...';
  double? _lat;
  double? _lon;
  bool _showAltitude = false;
  String _altitudeText = '';
  bool _showStyledNote = false;
  String _styledNoteText = '';
  bool _showTag = false;
  String _tagText = '';
  bool _showVerifyCode = true;
  bool _showCustomNotes = false;
  final List<TimemarkNoteItem> _customNotes = [];
  String _nextPhotoCode = PhotoCodeService.generateCode();

  // Pengaturan Kamera
  bool _showGrid3x3 = false;
  bool _showSideVerifyCode = true;
  final int _timerSeconds = 0; // 0, 3, 5, 10

  TimemarkBottomMode _bottomMode = TimemarkBottomMode.foto;
  File? _pickedGalleryBackground;
  final List<String> _capturedStampedPaths = [];
  bool _isProcessingCapture = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSettings();
    _startLiveClock();
    _enableVolumeDownShutter();
    _requestInitialPermissionsAndInit();
  }

  /// Putaran UI searah jarum jam (dalam 90° quarterTurns) agar watermark terbaca tegak
  /// saat HP dimiringkan:
  /// - 0°   (portrait tegak)             -> 0 turns, bitmap rotate 0°
  /// - 270° (landscape, sisi kanan atas) -> 1 turn (+90° CW), bitmap rotate 270° (-90°)
  /// - 90°  (landscape, sisi kiri atas)  -> 3 turns (-90°), bitmap rotate 90° (+90°)
  /// - 180° (terbalik)                   -> 2 turns (180°), bitmap rotate 180°
  int get _watermarkUiQuarterTurns {
    switch (_deviceOrientationDeg) {
      case 270:
        return 1;
      case 90:
        return 3;
      case 180:
        return 2;
      default:
        return 0;
    }
  }

  /// Derajat rotasi searah jarum jam untuk meluruskan gambar hasil capture (PixelCopy/Video)
  /// agar foto landscape tersimpan tegak lurus horizontal di Galeri & WhatsApp.
  int get _captureBitmapRotationDegrees {
    switch (_deviceOrientationDeg) {
      case 270:
        return 270;
      case 90:
        return 90;
      case 180:
        return 180;
      default:
        return 0;
    }
  }

  double get _uiIconTurns {
    switch (_deviceOrientationDeg) {
      case 270:
        return 0.25;
      case 90:
        return -0.25;
      case 180:
        return 0.5;
      default:
        return 0.0;
    }
  }

  bool get _isLandscapeOrientation =>
      _deviceOrientationDeg == 90 || _deviceOrientationDeg == 270;

  void _enableVolumeDownShutter() {
    if (!Platform.isAndroid) return;
    _videoWatermarkChannel.setMethodCallHandler((call) async {
      if (!mounted) return;
      if (call.method == 'onVolumeDownShutter') {
        _captureAndStampPhoto();
      } else if (call.method == 'onDeviceOrientationChanged') {
        final args = call.arguments;
        final deg = (args is Map ? (args['degrees'] as num?)?.toInt() : null) ?? 0;
        if (deg != _deviceOrientationDeg &&
            (deg == 0 || deg == 90 || deg == 180 || deg == 270)) {
          setState(() {
            _deviceOrientationDeg = deg;
          });
        }
      }
    });
    _videoWatermarkChannel
        .invokeMethod('setVolumeShutterEnabled', {'enabled': true})
        .catchError((_) {});
    _videoWatermarkChannel
        .invokeMethod<int>('setOrientationListenerEnabled', {'enabled': true})
        .then((initialDeg) {
      if (mounted &&
          initialDeg != null &&
          initialDeg != _deviceOrientationDeg &&
          (initialDeg == 0 ||
              initialDeg == 90 ||
              initialDeg == 180 ||
              initialDeg == 270)) {
        setState(() => _deviceOrientationDeg = initialDeg);
      }
    }).catchError((_) {});
  }

  void _disableVolumeDownShutter() {
    if (!Platform.isAndroid) return;
    _videoWatermarkChannel.setMethodCallHandler(null);
    _videoWatermarkChannel
        .invokeMethod('setVolumeShutterEnabled', {'enabled': false})
        .catchError((_) {});
    _videoWatermarkChannel
        .invokeMethod('setOrientationListenerEnabled', {'enabled': false})
        .catchError((_) {});
  }

  /// Langsung meminta izin Kamera, Lokasi GPS, dan Penyimpanan/Media saat masuk
  /// mode Foto Mark agar GPS, lensa Ultrawide, & album Foto Lokal langsung aktif.
  Future<void> _requestInitialPermissionsAndInit() async {
    try {
      await [
        Permission.camera,
        Permission.locationWhenInUse,
        Permission.photos,
        Permission.videos,
        Permission.storage,
      ].request();
    } catch (_) {}
    if (!mounted) return;

    // Segarkan daftar kamera setelah izin kamera diberikan agar lensa belakang
    // tambahan (Ultrawide) yang sebelumnya tersembunyi bisa langsung terdeteksi.
    try {
      final refreshed = await availableCameras();
      if (refreshed.isNotEmpty) {
        globalCameras = refreshed;
      }
    } catch (_) {}

    if (!mounted) return;
    _initCamera(_selectedCameraIndex);
    _refreshLiveGpsLocation();
    _loadLocalAlbumPhotos();
  }

  /// Memindai folder album lokal "Grid & TimeMark" (Foto & Video) agar tombol
  /// "Foto Lokal" langsung menampilkan thumbnail & riwayat jepretan/rekaman terbaru.
  Future<void> _loadLocalAlbumPhotos() async {
    try {
      const candidates = [
        '/storage/emulated/0/Pictures/Grid & TimeMark',
        '/storage/emulated/0/Movies/Grid & TimeMark',
        '/storage/emulated/0/DCIM/Grid & TimeMark',
      ];
      final found = <File>[];
      for (final dirPath in candidates) {
        final dir = Directory(dirPath);
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is File) {
              final lower = entity.path.toLowerCase();
              if (lower.endsWith('.png') ||
                  lower.endsWith('.jpg') ||
                  lower.endsWith('.jpeg') ||
                  lower.endsWith('.webp') ||
                  lower.endsWith('.mp4') ||
                  lower.endsWith('.mov')) {
                found.add(entity);
              }
            }
          }
        }
      }
      if (found.isEmpty || !mounted) return;
      found.sort((a, b) =>
          b.statSync().modified.compareTo(a.statSync().modified));
      final merged = <String>[
        ..._capturedStampedPaths.where((p) => File(p).existsSync()),
      ];
      for (final f in found.take(60)) {
        if (!merged.contains(f.path)) {
          merged.add(f.path);
        }
      }
      if (!mounted) return;
      setState(() {
        _capturedStampedPaths
          ..clear()
          ..addAll(merged);
      });
    } catch (_) {
      // Abaikan jika izin penyimpanan belum diberikan atau di platform non-Android
    }
  }

  Future<void> _loadSettings() async {
    final s = await AppSettingsService.loadTimemarkSettings();
    if (!mounted) return;
    final validTemplateIds = {'none', ...kTimemarkTemplates.map((t) => t.id)};
    setState(() {
      _activeTemplateId = validTemplateIds.contains(s.activeTemplateId)
          ? s.activeTemplateId
          : 'catatan_lapangan';
      _accentColor = Color(s.accentColorValue);
      _showSubject = s.showSubject;
      _subjectText = s.subjectText;
      _showDate = s.showDate;
      _watermarkOpacity = s.watermarkOpacity;
      _watermarkScale = s.watermarkScale;
      _watermarkFontColor = Color(s.watermarkFontColorValue);
      _aspectRatioId = s.aspectRatioId;
      if (s.lastCapturedPath != null &&
          s.lastCapturedPath!.isNotEmpty &&
          File(s.lastCapturedPath!).existsSync() &&
          !_capturedStampedPaths.contains(s.lastCapturedPath)) {
        _capturedStampedPaths.add(s.lastCapturedPath!);
      }
      _showLogo = s.showLogo;
      if (s.logoPath != null && File(s.logoPath!).existsSync()) {
        _logoFile = File(s.logoPath!);
      }
      _showCompany = s.showCompany;
      _companyName = s.companyName;
      _showOfficerName = s.showOfficerName;
      _officerName = s.officerName;
      _showBusinessCard = s.showBusinessCard;
      _businessCardRole = s.businessCardRole;
      _showTime = s.showTime;
      _showAddress = s.showAddress;
      _showMiniMap = s.showMiniMap;
      _showCoordinates = s.showCoordinates;
      _showAltitude = s.showAltitude;
      _showStyledNote = s.showStyledNote;
      _styledNoteText = s.styledNoteText;
      _showTag = s.showTag;
      _tagText = s.tagText;
      _showVerifyCode = s.showVerifyCode;
      _showCustomNotes = s.showCustomNotes;
      _customNotes.clear();
      for (final m in s.customNotes) {
        _customNotes.add(TimemarkNoteItem(
          title: m['title'] ?? '',
          content: m['content'] ?? '',
        ));
      }
      _showGrid3x3 = s.showGrid3x3;
      _showSideVerifyCode = s.showSideVerifyCode;
      _bottomMode = TimemarkBottomMode.values.firstWhere(
        (m) => m.name == s.bottomModeName,
        orElse: () => TimemarkBottomMode.foto,
      );
    });
  }

  void _saveSettings() {
    AppSettingsService.saveTimemarkSettings(TimemarkSettingsData(
      activeTemplateId: _activeTemplateId,
      accentColorValue: _accentColor.toARGB32(),
      showLogo: _showLogo,
      logoPath: _logoFile?.path,
      showCompany: _showCompany,
      companyName: _companyName,
      showOfficerName: _showOfficerName,
      officerName: _officerName,
      showBusinessCard: _showBusinessCard,
      businessCardRole: _businessCardRole,
      showTime: _showTime,
      showAddress: _showAddress,
      showMiniMap: _showMiniMap,
      showCoordinates: _showCoordinates,
      showAltitude: _showAltitude,
      showStyledNote: _showStyledNote,
      styledNoteText: _styledNoteText,
      showTag: _showTag,
      tagText: _tagText,
      showVerifyCode: _showVerifyCode,
      showCustomNotes: _showCustomNotes,
      customNotes: _customNotes
          .map((n) => {'title': n.title, 'content': n.content})
          .toList(),
      showGrid3x3: _showGrid3x3,
      showSideVerifyCode: _showSideVerifyCode,
      bottomModeName: _bottomMode.name,
      showSubject: _showSubject,
      subjectText: _subjectText,
      showDate: _showDate,
      watermarkOpacity: _watermarkOpacity,
      watermarkScale: _watermarkScale,
      watermarkFontColorValue: _watermarkFontColor.toARGB32(),
      aspectRatioId: _aspectRatioId,
      lastCapturedPath:
          _capturedStampedPaths.isNotEmpty ? _capturedStampedPaths.first : null,
    ));
  }

  @override
  void dispose() {
    _disableVolumeDownShutter();
    _saveSettings();
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _zoomWheelAutoHideTimer?.cancel();
    _focusOverlayHideTimer?.cancel();
    _exposureThrottleTimer?.cancel();
    _recordingTimer?.cancel();
    _zoomNotifier.dispose();
    _exposureUiNotifier.dispose();
    _isDraggingExposureNotifier.dispose();
    if (_isNativeUltrawideActive) {
      _videoWatermarkChannel
          .invokeMethod('stopNativeUltrawidePreview')
          .catchError((_) {});
    }
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isNativeUltrawideActive) {
      if (state == AppLifecycleState.inactive) {
        _videoWatermarkChannel
            .invokeMethod('stopNativeUltrawidePreview')
            .catchError((_) {});
      } else if (state == AppLifecycleState.resumed) {
        _enterNativeUltrawideMode();
      }
      return;
    }
    final CameraController? cameraController = _cameraController;
    if (cameraController == null || !cameraController.value.isInitialized) {
      return;
    }
    if (state == AppLifecycleState.inactive) {
      cameraController.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _initCamera(_selectedCameraIndex);
    }
  }

  void _startLiveClock() {
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      // Jangan ubah jam saat proses jepret berlangsung (waktu dibekukan)
      if (mounted && !_isProcessingCapture) {
        setState(() {
          _now = DateTime.now();
        });
      }
    });
  }

  Future<void> _initCamera(
    int cameraIndex, {
    double? targetZoom,
    bool preferUltrawidePreset = false,
  }) async {
    if (globalCameras.isEmpty) {
      try {
        globalCameras = await availableCameras();
      } catch (_) {}
    }
    if (globalCameras.isEmpty) return;

    // Deteksi lensa belakang asli lewat Camera2 native (panjang fokus 35mm eq + CONTROL_ZOOM_RATIO_RANGE)
    // agar lensa Ultrawide terpisah atau multi-camera logical selalu terpilih akurat (bukan lensa makro/depth).
    if (Platform.isAndroid && _cachedLensInfo == null) {
      try {
        final rawMap = await _videoWatermarkChannel
            .invokeMapMethod<String, dynamic>('detectBackCameraLenses');
        if (rawMap != null) {
          _cachedLensInfo = rawMap;
        }
      } catch (_) {}
    }

    final backIndices = <int>[];
    for (int i = 0; i < globalCameras.length; i++) {
      if (globalCameras[i].lensDirection == CameraLensDirection.back) {
        backIndices.add(i);
      }
    }

    if (backIndices.isNotEmpty) {
      final primaryId = _cachedLensInfo?['primaryBackId'] as String?;
      final ultrawideId = _cachedLensInfo?['ultrawideBackId'] as String?;
      final nativeUltraId = _cachedLensInfo?['nativeUltrawideId'] as String?;
      final nativeParentId =
          _cachedLensInfo?['nativeParentLogicalId'] as String?;
      final ultraMode = _cachedLensInfo?['ultrawideMode'] as String?;
      final nativeUltraZoom =
          (_cachedLensInfo?['ultrawideZoomRatio'] as num?)?.toDouble();
      final nativeLogicalMin =
          (_cachedLensInfo?['logicalMinZoom'] as num?)?.toDouble() ?? 1.0;

      _logicalHardwareMinZoom = nativeLogicalMin;
      if (nativeUltraZoom != null &&
          nativeUltraZoom >= 0.45 &&
          nativeUltraZoom <= 0.85) {
        _ultrawideDisplayZoom =
            double.parse(nativeUltraZoom.toStringAsFixed(1));
      }

      if ((ultraMode == 'native_physical' || ultraMode == 'native_direct') &&
          nativeUltraId != null &&
          nativeUltraId.isNotEmpty) {
        _nativeUltrawideCameraId = nativeUltraId;
        _nativeUltrawideParentLogicalId = nativeParentId;
        _nativeUltrawideUsePhysicalRouting = ultraMode == 'native_physical';
      } else {
        _nativeUltrawideCameraId = null;
        _nativeUltrawideParentLogicalId = null;
        _nativeUltrawideUsePhysicalRouting = false;
      }

      // Cocokkan primaryBackId dengan globalCameras
      final matchedPrimary = primaryId != null
          ? backIndices
              .where((idx) => globalCameras[idx].name == primaryId)
              .firstOrNull
          : null;
      _primaryBackCameraIndex = matchedPrimary ?? backIndices.first;

      // Cocokkan ultrawideBackId dengan globalCameras (hanya jika benar-benar lensa lebar)
      final matchedUltra = ultrawideId != null
          ? backIndices
              .where((idx) => globalCameras[idx].name == ultrawideId)
              .firstOrNull
          : null;
      if (matchedUltra != null && matchedUltra != _primaryBackCameraIndex) {
        _hasUltrawideBackLens = true;
        _ultrawideCameraIndex = matchedUltra;
      } else if (_cachedLensInfo == null && backIndices.length > 1) {
        _hasUltrawideBackLens = true;
        _ultrawideCameraIndex = backIndices[1];
      } else {
        _hasUltrawideBackLens = false;
        _ultrawideCameraIndex = null;
      }

      // Jika pertama kali masuk kamera belakang, pakai lensa utama yang akurat
      if (!_isUsingSecondaryUltrawideLens &&
          cameraIndex < globalCameras.length &&
          globalCameras[cameraIndex].lensDirection ==
              CameraLensDirection.back) {
        cameraIndex = _primaryBackCameraIndex;
        _selectedCameraIndex = _primaryBackCameraIndex;
      }
    }

    final prevController = _cameraController;
    if (prevController != null) {
      await prevController.dispose();
    }

    final description = globalCameras[cameraIndex % globalCameras.length];
    final wantAudio = _bottomMode == TimemarkBottomMode.video;

    // Mode Video memakai 1080p (veryHigh 16:9) agar stabil & hemat ukuran,
    // sedangkan Mode Foto memakai ResolutionPreset.max (sensor penuh 4:3 asli)
    // agar bidang pandang 1x lebar & sama persis dengan kamera bawaan HP
    // (tanpa crop 16:9), namun tetap 0-delay karena jepret foto memakai PixelCopy.
    // Jika preferUltrawidePreset=true (HP yang mengunci <1x pada preset max 50MP),
    // gunakan veryHigh/high agar lensa ultrawide 8MP/12MP aktif!
    const presetsToTry = [
      ResolutionPreset.veryHigh,
      ResolutionPreset.high,
      ResolutionPreset.medium,
    ];
    final photoPresetsToTry = preferUltrawidePreset
        ? const [
            ResolutionPreset.veryHigh,
            ResolutionPreset.high,
            ResolutionPreset.medium,
          ]
        : const [
            ResolutionPreset.max,
            ResolutionPreset.veryHigh,
            ResolutionPreset.high,
            ResolutionPreset.medium,
          ];

    CameraController? controller;
    try {
      final list = wantAudio ? presetsToTry : photoPresetsToTry;
      for (final preset in list) {
        final candidate = CameraController(
          description,
          preset,
          enableAudio: wantAudio,
          imageFormatGroup: ImageFormatGroup.jpeg,
        );
        try {
          await candidate.initialize();
          controller = candidate;
          break;
        } catch (_) {
          await candidate.dispose();
          if (wantAudio) {
            // Fallback tanpa audio jika izin mikrofon ditolak user
            final silentCandidate = CameraController(
              description,
              preset,
              enableAudio: false,
              imageFormatGroup: ImageFormatGroup.jpeg,
            );
            try {
              await silentCandidate.initialize();
              controller = silentCandidate;
              break;
            } catch (_) {
              await silentCandidate.dispose();
            }
          }
        }
      }

      if (controller == null) {
        debugPrint('Gagal inisialisasi kamera pada semua preset resolusi.');
        return;
      }

      _cameraController = controller;
      await controller.setFlashMode(_flashMode);

      // Baca batas zoom asli dari hardware kamera bawaan HP
      final hwMinZoom = await controller.getMinZoomLevel();
      final hwMaxZoom = await controller.getMaxZoomLevel();

      _minAvailableZoom = hwMinZoom;
      _maxAvailableZoom = hwMaxZoom > hwMinZoom ? hwMaxZoom : 8.0;
      _isUsingUltrawidePresetFallback = preferUltrawidePreset;

      // Beberapa HP mid-range mengunci minZoom ke 1.0 saat preset max (50MP/64MP)
      // aktif, padahal CONTROL_ZOOM_RATIO_RANGE hardware punya <1.0x (ultrawide 8MP/12MP).
      if (!preferUltrawidePreset &&
          !_isFrontCameraActive &&
          hwMinZoom >= 0.95 &&
          _logicalHardwareMinZoom < 0.95) {
        _needsPresetFallbackForUltrawide = true;
        _ultrawideDisplayZoom =
            double.parse(_logicalHardwareMinZoom.clamp(0.5, 0.8).toStringAsFixed(1));
      } else if (hwMinZoom < 0.95) {
        _needsPresetFallbackForUltrawide = false;
        _ultrawideDisplayZoom =
            double.parse(hwMinZoom.clamp(0.5, 0.8).toStringAsFixed(1));
      }

      final initialZoom = (targetZoom ?? 1.0).clamp(hwMinZoom, _maxAvailableZoom);
      await controller.setZoomLevel(initialZoom);
      _currentZoom = _isUsingSecondaryUltrawideLens
          ? _ultrawideDisplayZoom
          : initialZoom;
      _zoomNotifier.value = _currentZoom;

      // Baca rentang exposure (kecerahan EV) asli dari sensor kamera HP
      try {
        final minEv = await controller.getMinExposureOffset();
        final maxEv = await controller.getMaxExposureOffset();
        final stepEv = await controller.getExposureOffsetStepSize();
        // Batasi rentang efektif maksimal [-3.0, +3.0] EV agar kurva kecerahan halus & presisi
        _minExposureOffset = minEv.clamp(-3.0, 0.0);
        _maxExposureOffset = (maxEv > minEv ? maxEv : 2.0).clamp(0.0, 3.0);
        _exposureStepSize = stepEv > 0 ? stepEv : 0.1;
        _currentExposureOffset =
            0.0.clamp(_minExposureOffset, _maxExposureOffset);
        _currentExposureNorm = 0.5;
        _exposureUiNotifier.value = 0.5;
        await controller.setExposureMode(ExposureMode.auto);
        await controller.setExposureOffset(_currentExposureOffset);
      } catch (_) {
        _minExposureOffset = -2.0;
        _maxExposureOffset = 2.0;
        _exposureStepSize = 0.1;
        _currentExposureOffset = 0.0;
        _currentExposureNorm = 0.5;
        _exposureUiNotifier.value = 0.5;
      }

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Gagal inisialisasi kamera: $e');
    }
  }

  bool get _isFrontCameraActive {
    if (globalCameras.isEmpty) return false;
    return globalCameras[_selectedCameraIndex % globalCameras.length]
            .lensDirection ==
        CameraLensDirection.front;
  }

  bool get _hasAnyUltrawideSupport =>
      !_isFrontCameraActive &&
      (_minAvailableZoom < 0.95 ||
          _hasUltrawideBackLens ||
          _needsPresetFallbackForUltrawide ||
          (_nativeUltrawideCameraId != null &&
              _bottomMode == TimemarkBottomMode.foto));

  double get _effectiveMinZoom {
    if (!_isFrontCameraActive) {
      if (_minAvailableZoom < 0.95) {
        return double.parse(_minAvailableZoom.toStringAsFixed(1));
      }
      if (_hasUltrawideBackLens ||
          _needsPresetFallbackForUltrawide ||
          (_nativeUltrawideCameraId != null &&
              _bottomMode == TimemarkBottomMode.foto)) {
        return _ultrawideDisplayZoom;
      }
    }
    return _minAvailableZoom;
  }

  Future<void> _enterNativeUltrawideMode() async {
    if (!Platform.isAndroid ||
        _nativeUltrawideCameraId == null ||
        _isSwitchingUltrawide) {
      return;
    }
    _isSwitchingUltrawide = true;
    try {
      // Lepaskan CameraX terlebih dahulu agar hardware kamera bebas dibuka Camera2
      final prev = _cameraController;
      _cameraController = null;
      if (prev != null) {
        try {
          await prev.dispose();
        } catch (_) {}
      }

      Map<String, dynamic>? started;
      try {
        started = await _videoWatermarkChannel
            .invokeMapMethod<String, dynamic>('startNativeUltrawidePreview', {
          'cameraId': _nativeUltrawideCameraId,
          'parentLogicalId': _nativeUltrawideParentLogicalId,
          'usePhysicalRouting': _nativeUltrawideUsePhysicalRouting,
          'flashTorch': _flashMode == FlashMode.torch,
        });
      } catch (_) {
        // Jika routing physical gagal (sering terjadi di Xiaomi/Redmi), coba buka ID langsung!
        if (_nativeUltrawideUsePhysicalRouting) {
          try {
            started = await _videoWatermarkChannel.invokeMapMethod<String,
                dynamic>('startNativeUltrawidePreview', {
              'cameraId': _nativeUltrawideCameraId,
              'parentLogicalId': null,
              'usePhysicalRouting': false,
              'flashTorch': _flashMode == FlashMode.torch,
            });
            if (started != null) {
              _nativeUltrawideUsePhysicalRouting = false;
            }
          } catch (_) {
            started = null;
          }
        }
      }

      final texId = (started?['textureId'] as num?)?.toInt();
      if (started != null && texId != null) {
        if (!mounted) return;
        final minEv = (started['minEv'] as num?)?.toDouble() ?? -2.0;
        final maxEv = (started['maxEv'] as num?)?.toDouble() ?? 2.0;
        final stepEv = (started['stepEv'] as num?)?.toDouble() ?? 0.1;
        setState(() {
          _isNativeUltrawideActive = true;
          _nativeUltrawideTextureId = texId;
          _nativeUltrawidePreviewW =
              (started!['width'] as num?)?.toDouble() ?? 1440;
          _nativeUltrawidePreviewH =
              (started['height'] as num?)?.toDouble() ?? 1080;
          _nativeUltrawideSensorOrientation =
              (started['sensorOrientation'] as num?)?.toInt() ?? 90;
          _nativeUltrawideHandlesRotation =
              (started['handlesCropAndRotation'] as bool?) ?? false;
          _minExposureOffset = minEv.clamp(-3.0, 0.0);
          _maxExposureOffset = (maxEv > minEv ? maxEv : 2.0).clamp(0.0, 3.0);
          _exposureStepSize = stepEv > 0 ? stepEv : 0.1;
          _currentExposureOffset = 0.0;
          _currentExposureNorm = 0.5;
          _exposureUiNotifier.value = 0.5;
          _currentZoom = _ultrawideDisplayZoom;
          _zoomNotifier.value = _ultrawideDisplayZoom;
        });
      } else {
        // Firmware HP mengunci akses lensa ultrawide untuk aplikasi pihak ketiga
        _nativeUltrawideCameraId = null;
        _isNativeUltrawideActive = false;
        _nativeUltrawideTextureId = null;
        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Lensa ultrawide dikunci oleh sistem HP ini (kembali ke 1x).',
              ),
              duration: Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        await _initCamera(_primaryBackCameraIndex, targetZoom: 1.0);
      }
    } finally {
      _isSwitchingUltrawide = false;
    }
  }

  Future<void> _exitNativeUltrawideMode() async {
    if (!_isNativeUltrawideActive) return;
    try {
      await _videoWatermarkChannel.invokeMethod('stopNativeUltrawidePreview');
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isNativeUltrawideActive = false;
        _nativeUltrawideTextureId = null;
      });
    } else {
      _isNativeUltrawideActive = false;
      _nativeUltrawideTextureId = null;
    }
  }

  void _openZoomWheel() {
    _zoomWheelAutoHideTimer?.cancel();
    if (!_showZoomWheel) {
      setState(() => _showZoomWheel = true);
    }
  }

  void _scheduleZoomWheelAutoHide() {
    _zoomWheelAutoHideTimer?.cancel();
    _zoomWheelAutoHideTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
    });
  }

  void _closeZoomWheel() {
    _zoomWheelAutoHideTimer?.cancel();
    if (_showZoomWheel) {
      setState(() => _showZoomWheel = false);
    }
  }

  Future<void> _refreshLiveGpsLocation() async {
    try {
      final snapshot = await LocationService.getCurrentLocationSnapshot();
      if (!mounted) return;
      setState(() {
        _lat = snapshot.latitude;
        _lon = snapshot.longitude;
        _coordinatesText = snapshot.coordinatesText;
        _altitudeText = '${snapshot.altitude.toStringAsFixed(0)} m';
        if (snapshot.addressLine.isNotEmpty &&
            snapshot.addressLine != 'Alamat tidak ditemukan') {
          _addressText = snapshot.addressLine;
        } else {
          _addressText = 'Alamat tidak ditemukan (koordinat tetap valid)';
        }
      });
    } catch (e) {
      if (!mounted) return;
      // Jangan pernah memakai lokasi palsu: tampilkan alasan sebenarnya
      setState(() {
        _addressText = e.toString().replaceFirst('Exception: ', '');
        _coordinatesText = 'GPS belum tersedia';
      });
    }
  }

  Future<void> _setCameraZoom(double zoom, {bool keepWheelOpen = false}) async {
    final controller = _cameraController;

    // Jika HP menyembunyikan Ultrawide di physicalCameraIds / hidden OEM ID (jalur Native Camera2)
    if (zoom < 1.0 &&
        _bottomMode == TimemarkBottomMode.foto &&
        _minAvailableZoom >= 0.95 &&
        !_hasUltrawideBackLens &&
        !_needsPresetFallbackForUltrawide &&
        _nativeUltrawideCameraId != null) {
      if (!_isNativeUltrawideActive) {
        await _enterNativeUltrawideMode();
      }
      if (!mounted) return;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    // Jika kembali dari jalur Native Camera2 Ultrawide ke >= 1.0x
    if (zoom >= 1.0 && _isNativeUltrawideActive) {
      await _exitNativeUltrawideMode();
      await _initCamera(_primaryBackCameraIndex, targetZoom: zoom);
      if (!mounted) return;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    // Jika HP mengunci <1.0x saat ResolutionPreset.max (50MP), pindah sementara ke
    // preset veryHigh/high agar lensa Ultrawide 8MP/12MP dari logical multi-camera aktif!
    if (zoom < 1.0 &&
        _minAvailableZoom >= 0.95 &&
        _needsPresetFallbackForUltrawide &&
        !_isUsingUltrawidePresetFallback) {
      await _initCamera(
        _primaryBackCameraIndex,
        targetZoom: zoom,
        preferUltrawidePreset: true,
      );
      if (!mounted) return;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    // Jika kembali dari mode fallback ultrawide ke >= 1.0x, kembalikan sensor penuh 4:3 (max)
    if (zoom >= 1.0 && _isUsingUltrawidePresetFallback) {
      await _initCamera(
        _primaryBackCameraIndex,
        targetZoom: zoom,
        preferUltrawidePreset: false,
      );
      if (!mounted) return;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    // Jika HP memisahkan lensa Ultrawide sebagai kamera belakang ke-2 (bukan via minZoom < 1.0)
    if (zoom < 1.0 &&
        _minAvailableZoom >= 1.0 &&
        _hasUltrawideBackLens &&
        _ultrawideCameraIndex != null) {
      if (!_isUsingSecondaryUltrawideLens) {
        _isUsingSecondaryUltrawideLens = true;
        _selectedCameraIndex = _ultrawideCameraIndex!;
        await _initCamera(_selectedCameraIndex, targetZoom: 1.0);
      }
      if (!mounted) return;
      _currentZoom = zoom;
      _zoomNotifier.value = zoom;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    // Jika kembali dari lensa Ultrawide terpisah ke lensa utama (>= 1.0x)
    if (zoom >= 1.0 && _isUsingSecondaryUltrawideLens) {
      _isUsingSecondaryUltrawideLens = false;
      _selectedCameraIndex = _primaryBackCameraIndex;
      await _initCamera(_selectedCameraIndex, targetZoom: zoom);
      if (!mounted) return;
      _currentZoom = zoom;
      _zoomNotifier.value = zoom;
      if (!keepWheelOpen && _showZoomWheel) {
        setState(() => _showZoomWheel = false);
      }
      return;
    }

    final clamped = zoom.clamp(_minAvailableZoom, _maxAvailableZoom);
    _currentZoom = clamped;
    // Update ValueNotifier tanpa rebuild seluruh layar kamera (mulus 60 FPS di HP mid-range)
    _zoomNotifier.value = clamped;
    if (!keepWheelOpen && _showZoomWheel) {
      setState(() => _showZoomWheel = false);
    }

    if (controller != null && controller.value.isInitialized) {
      _pendingHardwareZoom = clamped;
      _pumpHardwareZoom();
    }
  }

  /// Sistem antrean "latest-wins" untuk hardware zoom agar CameraX/MediaTek tidak
  /// kebanjiran ratusan request setZoomLevel per detik saat roda digulir cepat.
  Future<void> _pumpHardwareZoom() async {
    if (_isApplyingHardwareZoom) return;
    _isApplyingHardwareZoom = true;
    try {
      while (_pendingHardwareZoom != null && mounted) {
        final target = _pendingHardwareZoom!;
        _pendingHardwareZoom = null;
        final controller = _cameraController;
        if (controller != null && controller.value.isInitialized) {
          try {
            await controller.setZoomLevel(target);
          } catch (_) {}
        }
      }
    } finally {
      _isApplyingHardwareZoom = false;
    }
  }

  void _scheduleFocusOverlayHide() {
    _focusOverlayHideTimer?.cancel();
    _focusOverlayHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_isDraggingExposure) {
        setState(() {
          _showFocusExposureOverlay = false;
        });
      }
    });
  }

  void _setCameraExposureNormalized(double norm) {
    final clampedNorm = norm.clamp(0.0, 1.0);
    _currentExposureNorm = clampedNorm;
    // Update posisi visual matahari secara kontinu 1:1 (120fps tanpa patah-patah)
    _exposureUiNotifier.value = clampedNorm;

    // Petakan 0.0..0.5 -> [minEV..0] dan 0.5..1.0 -> [0..maxEV]
    final rawEv = clampedNorm >= 0.5
        ? ((clampedNorm - 0.5) * 2.0) * _maxExposureOffset
        : ((0.5 - clampedNorm) * 2.0) * _minExposureOffset;
    final snapped = _exposureStepSize > 0
        ? (rawEv / _exposureStepSize).round() * _exposureStepSize
        : rawEv;
    final finalEv = snapped.clamp(_minExposureOffset, _maxExposureOffset);
    if ((finalEv - _currentExposureOffset).abs() < 0.005) return;

    _currentExposureOffset = finalEv;

    if (_isNativeUltrawideActive) {
      _dispatchHardwareExposure(finalEv);
      return;
    }

    final controller = _cameraController;
    if (controller != null && controller.value.isInitialized) {
      _dispatchHardwareExposure(finalEv);
    }
  }

  /// Kirim perubahan exposure (EV) non-blocking setiap ~32ms (30fps) tanpa
  /// menunggu callback AE 150ms dari permintaan sebelumnya agar transisi terang/gelap
  /// pada sensor Camera2 berjalan mulus di setiap frame kamera.
  void _dispatchHardwareExposure(double targetEv, {bool immediate = false}) {
    final controller = _cameraController;
    if (!_isNativeUltrawideActive &&
        (controller == null || !controller.value.isInitialized)) {
      return;
    }

    final now = DateTime.now();
    final elapsedMs = _lastExposureDispatchTime == null
        ? 999
        : now.difference(_lastExposureDispatchTime!).inMilliseconds;

    if (immediate || elapsedMs >= 32) {
      _exposureThrottleTimer?.cancel();
      _pendingHardwareExposure = null;
      _lastExposureDispatchTime = now;
      if (_isNativeUltrawideActive) {
        _videoWatermarkChannel
            .invokeMethod('setNativeUltrawideExposure', {'ev': targetEv})
            .catchError((_) {});
      } else {
        controller!.setExposureOffset(targetEv).catchError((_) => targetEv);
      }
    } else {
      _pendingHardwareExposure = targetEv;
      if (_exposureThrottleTimer == null || !_exposureThrottleTimer!.isActive) {
        _exposureThrottleTimer =
            Timer(Duration(milliseconds: 32 - elapsedMs), () {
          final next = _pendingHardwareExposure;
          if (next != null && mounted) {
            _dispatchHardwareExposure(next, immediate: true);
          }
        });
      }
    }
  }

  Future<void> _handleViewfinderTapFocus(TapUpDetails details) async {
    final controller = _cameraController;
    final localPos = details.localPosition;

    setState(() {
      _focusPointLocal = localPos;
      _focusTapSeq++;
      _showFocusExposureOverlay = true;
      _isDraggingExposure = false;
    });
    _isDraggingExposureNotifier.value = false;
    _scheduleFocusOverlayHide();

    if (controller == null || !controller.value.isInitialized) return;

    // Hitung koordinat normalisasi [0..1] tepat di dalam area preview kamera
    final boundaryBox =
        _stampBoundaryKey.currentContext?.findRenderObject() as RenderBox?;
    if (boundaryBox != null &&
        boundaryBox.hasSize &&
        boundaryBox.size.width > 0 &&
        boundaryBox.size.height > 0) {
      final inPreview = boundaryBox.globalToLocal(details.globalPosition);
      final nx = (inPreview.dx / boundaryBox.size.width).clamp(0.0, 1.0);
      final ny = (inPreview.dy / boundaryBox.size.height).clamp(0.0, 1.0);
      final norm = Offset(nx, ny);
      try {
        await controller.setFocusPoint(norm);
      } catch (_) {}
      try {
        await controller.setExposurePoint(norm);
      } catch (_) {}
    }

    // Reset exposure ke 0 EV (auto-expose pada titik fokus baru, sama seperti kamera bawaan)
    _setCameraExposureNormalized(0.5);
  }

  Future<void> _switchCamera() async {
    if (globalCameras.length < 2) return;
    if (_isNativeUltrawideActive) {
      await _exitNativeUltrawideMode();
    }
    _isUsingSecondaryUltrawideLens = false;
    _isUsingUltrawidePresetFallback = false;
    _focusOverlayHideTimer?.cancel();
    _showFocusExposureOverlay = false;
    _isDraggingExposure = false;
    // Beralih antara kamera Belakang Utama dan kamera Depan (via tombol atas atau Double-Tap layar)
    final currentDir =
        globalCameras[_selectedCameraIndex % globalCameras.length].lensDirection;
    final targetDir = currentDir == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;

    if (targetDir == CameraLensDirection.back) {
      _selectedCameraIndex = _primaryBackCameraIndex;
    } else {
      final nextIdx =
          globalCameras.indexWhere((cam) => cam.lensDirection == targetDir);
      if (nextIdx != -1) {
        _selectedCameraIndex = nextIdx;
      } else {
        _selectedCameraIndex = (_selectedCameraIndex + 1) % globalCameras.length;
      }
    }
    await _initCamera(_selectedCameraIndex, targetZoom: 1.0);
    if (mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetDir == CameraLensDirection.front
                ? '🤳 Beralih ke Kamera Depan'
                : '📷 Beralih ke Kamera Belakang',
          ),
          duration: const Duration(milliseconds: 900),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _pickPhotoFromGallery() async {
    final XFile? picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    setState(() {
      _pickedGalleryBackground = File(picked.path);
    });
  }

  String _formatRecordingDuration(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _toggleVideoRecording() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kamera belum siap untuk merekam video.')),
        );
      }
      return;
    }

    if (_isRecordingVideo) {
      // Hentikan rekaman, bakar overlay TimeMark ke MP4 lewat GPU Media3, lalu simpan ke galeri
      _recordingTimer?.cancel();
      try {
        // Ambil PNG transparan overlay TimeMark tepat sebelum menghentikan rekaman
        String? wmPngPath;
        if (_activeTemplateId != 'none' || _showSideVerifyCode) {
          try {
            final ui.Image wmImage =
                await ImageExportService.captureBoundaryImage(
              boundaryKey: _watermarkOnlyBoundaryKey,
              pixelRatio: 2.5,
            );
            final ByteData? wmBytes =
                await wmImage.toByteData(format: ui.ImageByteFormat.png);
            wmImage.dispose();
            if (wmBytes != null) {
              final tempDir = await getTemporaryDirectory();
              final wmFile = File(
                  '${tempDir.path}/timemark_wm_${DateTime.now().millisecondsSinceEpoch}.png');
              await wmFile.writeAsBytes(wmBytes.buffer.asUint8List(),
                  flush: true);
              wmPngPath = wmFile.path;
            }
          } catch (_) {
            wmPngPath = null;
          }
        }

        final XFile videoFile = await controller.stopVideoRecording();
        if (mounted) {
          setState(() {
            _isRecordingVideo = false;
            _recordingSeconds = 0;
          });
        }

        String finalVideoPath = videoFile.path;
        bool hasStampedWatermark = false;

        if (wmPngPath != null && Platform.isAndroid) {
          if (mounted) {
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Menambahkan TimeMark ke video...'),
                duration: Duration(seconds: 6),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          try {
            final tempDir = await getTemporaryDirectory();
            final outPath =
                '${tempDir.path}/VideoMark_${DateTime.now().millisecondsSinceEpoch}.mp4';
            final stamped = await _videoWatermarkChannel.invokeMethod<String>(
              'burnWatermark',
              {
                'inputPath': videoFile.path,
                'watermarkPath': wmPngPath,
                'outputPath': outPath,
                'rotationDegrees': _captureBitmapRotationDegrees,
              },
            );
            if (stamped != null && File(stamped).existsSync()) {
              finalVideoPath = stamped;
              hasStampedWatermark = true;
            }
          } catch (e) {
            debugPrint('Fallback video tanpa watermark: $e');
          }
        }

        final hasAccess = await Gal.hasAccess(toAlbum: true);
        if (!hasAccess) {
          await Gal.requestAccess(toAlbum: true);
        }
        await Gal.putVideo(finalVideoPath, album: 'Grid & TimeMark');

        // Catat kode video ke riwayat lokal & langsung masukkan ke daftar Foto Lokal
        final videoCode = _nextPhotoCode;
        final videoTime = DateTime.now();
        try {
          await PhotoCodeService.save(PhotoRecord(
            code: videoCode,
            capturedAt: videoTime,
            latitude: _lat,
            longitude: _lon,
            address: _addressText,
            fileSha256: await PhotoCodeService.sha256OfFile(finalVideoPath),
          ));
        } catch (_) {}

        if (!mounted) return;
        setState(() {
          _capturedStampedPaths.insert(0, finalVideoPath);
          _nextPhotoCode = PhotoCodeService.generateCode();
        });
        _saveSettings();

        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(hasStampedWatermark
                ? 'Video TimeMark berhasil disimpan ke Galeri!'
                : 'Video berhasil disimpan ke Galeri!'),
            duration: const Duration(milliseconds: 1800),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _isRecordingVideo = false;
          _recordingSeconds = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menyimpan video: $e')),
        );
      }
      return;
    }

    // Mulai merekam video
    try {
      await controller.startVideoRecording();
      if (!mounted) return;
      setState(() {
        _isRecordingVideo = true;
        _recordingSeconds = 0;
        _showZoomWheel = false;
      });
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted && _isRecordingVideo) {
          setState(() => _recordingSeconds++);
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memulai rekaman video: $e')),
      );
    }
  }

  Future<void> _captureAndStampPhoto() async {
    if (_bottomMode == TimemarkBottomMode.video) {
      await _toggleVideoRecording();
      return;
    }
    if (_isProcessingCapture) return;

    // Bekukan waktu, lokasi, dan kode TEPAT saat shutter ditekan agar yang
    // tercetak di foto sama persis dengan yang tersimpan di riwayat.
    final shutterTime = DateTime.now();
    final shutterCode = _nextPhotoCode;
    final shutterLat = _lat;
    final shutterLon = _lon;
    final shutterAddress = _addressText;

    final controller = _cameraController;
    final hasLiveCamera = _isNativeUltrawideActive ||
        (controller != null && controller.value.isInitialized);
    final canUseZeroLagPixelCopy = Platform.isAndroid &&
        _pickedGalleryBackground == null &&
        hasLiveCamera &&
        _timerSeconds == 0 &&
        (_isNativeUltrawideActive ||
            _flashMode == FlashMode.off ||
            _flashMode == FlashMode.torch);

    if (canUseZeroLagPixelCopy) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      setState(() {
        _isProcessingCapture = true;
        _now = shutterTime;
        _showShutterFlash = false;
        _showZoomWheel = false;
        _hideUiForInstantCapture = true;
      });

      try {
        // Tunggu 1 frame + 1 vsync (~24ms) agar GPU selesai mempresentasikan
        // frame bersih tanpa garis grid 3x3, tombol floating, atau roda zoom.
        await WidgetsBinding.instance.endOfFrame;
        await Future.delayed(const Duration(milliseconds: 24));
        if (!mounted) return;

        final box =
            _stampBoundaryKey.currentContext?.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize) {
          final dpr = MediaQuery.of(context).devicePixelRatio;
          final origin = box.localToGlobal(Offset.zero);
          final leftPx = (origin.dx * dpr).round();
          final topPx = (origin.dy * dpr).round();
          final widthPx = (box.size.width * dpr).round();
          final heightPx = (box.size.height * dpr).round();

          final tempDir = await getTemporaryDirectory();
          final outPath =
              '${tempDir.path}/FotoMark_${DateTime.now().millisecondsSinceEpoch}.jpg';

          final capturedPath =
              await _videoWatermarkChannel.invokeMethod<String>(
            'captureWindowRegion',
            {
              'left': leftPx,
              'top': topPx,
              'width': widthPx,
              'height': heightPx,
              'outputPath': outPath,
              'quality': 94,
              'rotationDegrees': _captureBitmapRotationDegrees,
            },
          );

          if (capturedPath != null && File(capturedPath).existsSync()) {
            if (mounted) {
              setState(() {
                _hideUiForInstantCapture = false;
                _showShutterFlash = true;
                _isProcessingCapture = false;
                _nextPhotoCode = PhotoCodeService.generateCode();
                _capturedStampedPaths.insert(0, capturedPath);
              });
              Future.delayed(const Duration(milliseconds: 85), () {
                if (mounted && _showShutterFlash) {
                  setState(() => _showShutterFlash = false);
                }
              });
            }

            // Simpan ke Galeri & riwayat di background (0ms blokir shutter!)
            unawaited(_saveCapturedFileToGalleryAndHistory(
              savedPath: capturedPath,
              shutterCode: shutterCode,
              shutterTime: shutterTime,
              shutterLat: shutterLat,
              shutterLon: shutterLon,
              shutterAddress: shutterAddress,
            ));
            return;
          }
        }
      } catch (e) {
        debugPrint('PixelCopy fallback ke takePicture: $e');
      }

      if (mounted) {
        setState(() => _hideUiForInstantCapture = false);
      }
    }

    setState(() {
      _isProcessingCapture = true;
      _now = shutterTime;
      _showShutterFlash = true;
    });
    Future.delayed(const Duration(milliseconds: 95), () {
      if (mounted && _showShutterFlash) {
        setState(() => _showShutterFlash = false);
      }
    });

    try {
      if (_timerSeconds > 0) {
        await Future.delayed(Duration(seconds: _timerSeconds));
      }

      // JALUR FLASH / ANDROID 7 (Native Compositing via takePicture):
      // Ambil overlay watermark transparan secara paralel dengan takePicture(),
      // lalu gabungkan di thread background Kotlin tanpa membekukan preview kamera!
      if (Platform.isAndroid &&
          _pickedGalleryBackground == null &&
          controller != null &&
          controller.value.isInitialized) {
        double viewfinderAspect = _activeAspectOption.ratio ?? 0.75;
        final boundaryBox =
            _stampBoundaryKey.currentContext?.findRenderObject() as RenderBox?;
        if (boundaryBox != null &&
            boundaryBox.hasSize &&
            boundaryBox.size.height > 0) {
          viewfinderAspect = boundaryBox.size.width / boundaryBox.size.height;
        }
        final isFrontCam = _isFrontCameraActive;
        final wantWatermark =
            _activeTemplateId != 'none' || _showSideVerifyCode;

        // Jalankan takePicture() & capture lapisan watermark transparan secara PARALEL
        final shotFuture = controller.takePicture();
        final wmFuture = wantWatermark
            ? ImageExportService.captureBoundaryImage(
                boundaryKey: _watermarkOnlyBoundaryKey,
                pixelRatio: 2.5,
              ).then<ui.Image?>((img) => img).catchError((_) => null)
            : Future<ui.Image?>.value(null);

        final results = await Future.wait<dynamic>([shotFuture, wmFuture]);
        final XFile rawShot = results[0] as XFile;
        final ui.Image? wmImage = results[1] as ui.Image?;

        // SEGERA buka kunci shutter agar bisa langsung jepret foto berikutnya!
        if (mounted) {
          setState(() {
            _isProcessingCapture = false;
            _nextPhotoCode = PhotoCodeService.generateCode();
          });
        }

        unawaited(_finalizeNativePhotoInBackground(
          rawPhotoPath: rawShot.path,
          wmImage: wmImage,
          targetAspectRatio: viewfinderAspect,
          mirrorHorizontal: isFrontCam,
          rotationDegrees: _captureBitmapRotationDegrees,
          shutterCode: shutterCode,
          shutterTime: shutterTime,
          shutterLat: shutterLat,
          shutterLon: shutterLon,
          shutterAddress: shutterAddress,
        ));
        return;
      }

      // Jalur fallback (foto dari galeri / iOS / test)
      if (_pickedGalleryBackground == null &&
          controller != null &&
          controller.value.isInitialized) {
        final XFile rawShot = await controller.takePicture();
        if (!mounted) return;
        final provider = ResizeImage(FileImage(File(rawShot.path)), width: 2048);
        await precacheImage(provider, context);
        if (!mounted) return;
        setState(() {
          _capturedFreezeProvider = provider;
        });
      }

      await WidgetsBinding.instance.endOfFrame;
      if (_showMiniMap) {
        await Future.delayed(const Duration(milliseconds: 350));
      } else {
        await Future.delayed(const Duration(milliseconds: 40));
      }

      final ui.Image snapshot = await ImageExportService.captureBoundaryImage(
        boundaryKey: _stampBoundaryKey,
      );

      if (mounted) {
        setState(() {
          _capturedFreezeProvider = null;
          _pickedGalleryBackground = null;
          _isProcessingCapture = false;
          _nextPhotoCode = PhotoCodeService.generateCode();
        });
      }

      unawaited(_finalizePhotoSaveInBackground(
        snapshot: snapshot,
        shutterCode: shutterCode,
        shutterTime: shutterTime,
        shutterLat: shutterLat,
        shutterLon: shutterLon,
        shutterAddress: shutterAddress,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _capturedFreezeProvider = null;
        _pickedGalleryBackground = null;
        _isProcessingCapture = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengambil foto: $e')),
      );
    }
  }

  Future<void> _saveCapturedFileToGalleryAndHistory({
    required String savedPath,
    required String shutterCode,
    required DateTime shutterTime,
    required double? shutterLat,
    required double? shutterLon,
    required String shutterAddress,
  }) async {
    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        await Gal.requestAccess(toAlbum: true);
      }
      await Gal.putImage(savedPath, album: 'Grid & TimeMark');
      _saveSettings();
      try {
        await PhotoCodeService.save(PhotoRecord(
          code: shutterCode,
          capturedAt: shutterTime,
          latitude: shutterLat,
          longitude: shutterLon,
          address: shutterAddress,
          fileSha256: await PhotoCodeService.sha256OfFile(savedPath),
        ));
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan foto: $e')),
      );
    }
  }

  Future<void> _finalizeNativePhotoInBackground({
    required String rawPhotoPath,
    required ui.Image? wmImage,
    required double targetAspectRatio,
    required bool mirrorHorizontal,
    required int rotationDegrees,
    required String shutterCode,
    required DateTime shutterTime,
    required double? shutterLat,
    required double? shutterLon,
    required String shutterAddress,
  }) async {
    try {
      Uint8List? wmRgba;
      int wmW = 0;
      int wmH = 0;
      if (wmImage != null) {
        try {
          wmW = wmImage.width;
          wmH = wmImage.height;
          final bd = await wmImage.toByteData(format: ui.ImageByteFormat.rawRgba);
          wmRgba = bd?.buffer.asUint8List();
        } finally {
          wmImage.dispose();
        }
      }

      final tempDir = await getTemporaryDirectory();
      final outPath =
          '${tempDir.path}/FotoMark_${DateTime.now().millisecondsSinceEpoch}.jpg';

      final compositedPath =
          await _videoWatermarkChannel.invokeMethod<String>(
        'compositePhotoWithWatermark',
        {
          'rawPhotoPath': rawPhotoPath,
          'watermarkRgba': wmRgba,
          'wmWidth': wmW,
          'wmHeight': wmH,
          'targetAspectRatio': targetAspectRatio,
          'mirrorHorizontal': mirrorHorizontal,
          'rotationDegrees': rotationDegrees,
          'outputPath': outPath,
          'quality': 93,
        },
      );

      final savedPath = compositedPath ?? rawPhotoPath;
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        await Gal.requestAccess(toAlbum: true);
      }
      await Gal.putImage(savedPath, album: 'Grid & TimeMark');

      if (mounted) {
        setState(() {
          _capturedStampedPaths.insert(0, savedPath);
        });
        _saveSettings();
      }

      try {
        await PhotoCodeService.save(PhotoRecord(
          code: shutterCode,
          capturedAt: shutterTime,
          latitude: shutterLat,
          longitude: shutterLon,
          address: shutterAddress,
          fileSha256: await PhotoCodeService.sha256OfFile(savedPath),
        ));
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan foto: $e')),
      );
    }
  }

  Future<void> _finalizePhotoSaveInBackground({
    required ui.Image snapshot,
    required String shutterCode,
    required DateTime shutterTime,
    required double? shutterLat,
    required double? shutterLon,
    required String shutterAddress,
  }) async {
    try {
      final String savedPath = await ImageExportService.saveUiImageToGallery(
        image: snapshot,
        filePrefix: 'FotoMark',
      );

      if (mounted) {
        setState(() {
          _capturedStampedPaths.insert(0, savedPath);
        });
        _saveSettings();
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Foto tersimpan di Galeri'),
            duration: Duration(milliseconds: 1100),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      // Catat ke riwayat lokal (kode unik per foto + hash berkas)
      try {
        await PhotoCodeService.save(PhotoRecord(
          code: shutterCode,
          capturedAt: shutterTime,
          latitude: shutterLat,
          longitude: shutterLon,
          address: shutterAddress,
          fileSha256: await PhotoCodeService.sha256OfFile(savedPath),
        ));
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan foto: $e')),
      );
    }
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _surfaceBg => _isDark ? const Color(0xFF0F172A) : Colors.white;
  Color get _barBg => _isDark ? const Color(0xFF111827) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
  Color get _borderCol =>
      _isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
  Color get _textPrimary =>
      _isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  ThemeData get _sheetTheme => _isDark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: _surfaceBg,
      drawer: _buildLeftDrawer(context),
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context),
            if (_showFlashBar) _buildFlashDropdownBar(),
            if (_showRatioBar) _buildRatioDropdownBar(),
            Expanded(
              child: _buildViewfinderStack(),
            ),
            // Baris Pill Zoom Horizontal Dinamis (Hold -> Muncul Roda Zoom Melengkung)
            Container(
              width: double.infinity,
              color: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              child: ValueListenableBuilder<double>(
                valueListenable: _zoomNotifier,
                builder: (_, zoomVal, __) {
                  return CameraZoomPresetBar(
                    currentZoom: zoomVal,
                    minZoom: _effectiveMinZoom,
                    maxZoom: _maxAvailableZoom,
                    presets: buildHardwareZoomPresets(
                      minZoom: _minAvailableZoom,
                      maxZoom: _maxAvailableZoom,
                      isFrontCamera: _isFrontCameraActive,
                      hasUltrawideBackLens: _hasAnyUltrawideSupport,
                      ultrawidePresetZoom: _ultrawideDisplayZoom,
                    ),
                    isWheelOpen: _showZoomWheel,
                    onZoomChanged: (z) {
                      _setCameraZoom(z, keepWheelOpen: _showZoomWheel);
                      if (_showZoomWheel) _scheduleZoomWheelAutoHide();
                    },
                    onWheelOpen: _openZoomWheel,
                    onWheelInteractionEnd: _scheduleZoomWheelAutoHide,
                  );
                },
              ),
            ),
            _buildBottomControlPanel(context),
          ],
        ),
      ),
    );
  }

  CameraAspectOption get _activeAspectOption {
    for (final opt in kCameraAspectOptions) {
      if (opt.id == _aspectRatioId) return opt;
    }
    return kCameraAspectOptions.last;
  }

  // ===========================================================================
  // TOP BAR ADAPTIF LIGHT / DARK MODE (MENU | FLASH | RASIO | GPS | SWITCH CAMERA)
  // ===========================================================================
  Widget _buildTopBar(BuildContext context) {
    final ratioOpt = _activeAspectOption;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: _surfaceBg,
        border: Border(bottom: BorderSide(color: _borderCol)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.arrow_back_ios_new_rounded,
                    size: 19, color: _textPrimary),
                onPressed: () => Navigator.pop(context),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.menu_rounded, size: 22, color: _textPrimary),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _flashMode == FlashMode.off
                      ? Icons.flash_off_rounded
                      : Icons.flash_on_rounded,
                  size: 20,
                  color: _textPrimary,
                ),
                onPressed: () => setState(() {
                  _showFlashBar = !_showFlashBar;
                  if (_showFlashBar) _showRatioBar = false;
                }),
              ),
            ],
          ),
          // Tombol Rasio (4:3, 16:9, 1:1, Full — persis Truth Camera 00:44)
          GestureDetector(
            key: const ValueKey('camera_ratio_btn'),
            onTap: () => setState(() {
              _showRatioBar = !_showRatioBar;
              if (_showRatioBar) _showFlashBar = false;
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _showRatioBar
                    ? const Color(0xFF14B8A6).withValues(alpha: 0.2)
                    : _cardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _showRatioBar ? const Color(0xFF14B8A6) : _borderCol,
                ),
              ),
              child: Text(
                ratioOpt.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: _showRatioBar
                      ? const Color(0xFF14B8A6)
                      : _textPrimary,
                ),
              ),
            ),
          ),
          // Kanan: Indikator GPS + Switch Camera
          Row(
            children: [
              GestureDetector(
                onTap: () {
                  setState(() => _addressText = 'Mencari lokasi GPS...');
                  _refreshLiveGpsLocation();
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _lat != null
                        ? const Color(0xFF059669)
                        : const Color(0xFFD97706),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.my_location_rounded,
                          size: 10, color: Colors.white),
                      const SizedBox(width: 3),
                      Text(
                        _lat != null ? 'GPS' : 'GPS...',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.cameraswitch_outlined,
                    size: 21, color: _textPrimary),
                onPressed: _switchCamera,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRatioDropdownBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      color: _barBg,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: kCameraAspectOptions.map((opt) {
          final selected = _aspectRatioId == opt.id;
          return GestureDetector(
            onTap: () {
              setState(() {
                _aspectRatioId = opt.id;
                _showRatioBar = false;
              });
              _saveSettings();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0xFF14B8A6).withValues(alpha: 0.2)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF14B8A6)
                      : Colors.transparent,
                ),
              ),
              child: Text(
                opt.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: selected ? const Color(0xFF14B8A6) : _textSecondary,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildFlashDropdownBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      color: _barBg,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildFlashOption(FlashMode.off, 'Mati', Icons.flash_off_rounded),
          _buildFlashOption(FlashMode.always, 'Nyala', Icons.flash_on_rounded),
          _buildFlashOption(FlashMode.auto, 'Auto', Icons.flash_auto_rounded),
          _buildFlashOption(
              FlashMode.torch, 'Senter', Icons.flashlight_on_rounded),
        ],
      ),
    );
  }

  Widget _buildFlashOption(FlashMode mode, String label, IconData icon) {
    final selected = _flashMode == mode;
    final activeColor =
        _isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    return GestureDetector(
      onTap: () async {
        setState(() {
          _flashMode = mode;
          _showFlashBar = false;
        });
        if (_isNativeUltrawideActive) {
          await _videoWatermarkChannel.invokeMethod(
            'setNativeUltrawideTorch',
            {'enabled': mode == FlashMode.torch},
          ).catchError((_) {});
        } else {
          await _cameraController?.setFlashMode(mode);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? (_isDark
                  ? const Color(0xFFFBBF24).withValues(alpha: 0.18)
                  : const Color(0xFFFEF3C7))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 15, color: selected ? activeColor : _textSecondary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: selected ? activeColor : _textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // VIEWFINDER UTAMA + FLOATING EDIT CEPAT / ALAMAT + RODA ZOOM + OVERLAY WATERMARK
  // ===========================================================================
  Widget _buildViewfinderStack() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            if (_showZoomWheel) {
              _closeZoomWheel();
              return;
            }
            // Double-tap layar viewfinder (tanpa delay arena gesture) untuk balik kamera
            final now = DateTime.now();
            if (_lastViewfinderTapTime != null &&
                now.difference(_lastViewfinderTapTime!).inMilliseconds < 280) {
              _lastViewfinderTapTime = null;
              _focusOverlayHideTimer?.cancel();
              if (_showFocusExposureOverlay) {
                setState(() => _showFocusExposureOverlay = false);
              }
              if (!_isRecordingVideo) _switchCamera();
            } else {
              _lastViewfinderTapTime = now;
              _handleViewfinderTapFocus(details);
            }
          },
          onScaleStart: (details) {
            _baseScaleZoom = _currentZoom;
            if (details.pointerCount == 1 &&
                _showFocusExposureOverlay &&
                !_showZoomWheel) {
              _isDraggingExposure = true;
              _isDraggingExposureNotifier.value = true;
              _dragStartNorm = _currentExposureNorm;
              _dragStartY = details.focalPoint.dy;
              _focusOverlayHideTimer?.cancel();
            } else {
              _isDraggingExposure = false;
              _isDraggingExposureNotifier.value = false;
            }
          },
          onScaleUpdate: (details) {
            if (details.pointerCount >= 2) {
              if (_isDraggingExposure) {
                _isDraggingExposure = false;
                _isDraggingExposureNotifier.value = false;
                _scheduleFocusOverlayHide();
              }
              if ((details.scale - 1.0).abs() > 0.02) {
                final nextZ = (_baseScaleZoom * details.scale)
                    .clamp(_effectiveMinZoom, _maxAvailableZoom);
                _setCameraZoom(nextZ, keepWheelOpen: _showZoomWheel);
              }
            } else if (_isDraggingExposure && _showFocusExposureOverlay) {
              final dy = _dragStartY - details.focalPoint.dy;
              // 280px geser penuh (halus & presisi seperti kamera bawaan Xiaomi/iPhone)
              final nextNorm = _dragStartNorm + (dy / 280.0);
              _setCameraExposureNormalized(nextNorm);
            }
          },
          onScaleEnd: (_) {
            if (_isDraggingExposure) {
              _isDraggingExposure = false;
              _isDraggingExposureNotifier.value = false;
              _dispatchHardwareExposure(_currentExposureOffset, immediate: true);
              _scheduleFocusOverlayHide();
            }
          },
          child: Container(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Area yang di-capture ke Galeri (Foto + Watermark, mengikuti rasio pilihan)
                Center(
                  child: _activeAspectOption.ratio != null
                      ? AspectRatio(
                          aspectRatio: _activeAspectOption.ratio!,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _buildCaptureBoundaryContent(),
                              if (_showGrid3x3 && !_hideUiForInstantCapture)
                                _buildGrid3x3Lines(),
                            ],
                          ),
                        )
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            _buildCaptureBoundaryContent(),
                            if (_showGrid3x3 && !_hideUiForInstantCapture)
                              _buildGrid3x3Lines(),
                          ],
                        ),
                ),

                // Kotak Fokus Kuning + Pengatur Kecerahan Matahari (Exposure EV)
                if (_focusPointLocal != null &&
                    !_hideUiForInstantCapture &&
                    !_showZoomWheel)
                  AnimatedOpacity(
                    opacity: _showFocusExposureOverlay ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    child: _buildFocusExposureOverlay(constraints),
                  ),

            // Indikator REC saat merekam video
            if (_isRecordingVideo)
              Positioned(
                top: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.8)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(
                            color: Color(0xFFEF4444),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          _formatRecordingDuration(_recordingSeconds),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Efek kilatan shutter cepat saat jepret
            if (_showShutterFlash)
              IgnorePointer(
                child: Container(
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),

            // Tombol Floating Kanan: Edit Tanda Air + Alamat Terdekat
            if (!_showZoomWheel &&
                !_isRecordingVideo &&
                !_hideUiForInstantCapture)
              Positioned(
                right: 10,
                bottom: 12,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Tombol Edit Tanda Air (disamakan dengan ketuk watermark)
                    _buildRightFloatingIconButton(
                      icon: Icons.edit_note_rounded,
                      tooltip: 'Edit Tanda Air',
                      onTap: () => _openEditTemplateSheet(context),
                    ),
                    const SizedBox(height: 10),
                    // Tombol Pilih Alamat Terdekat (Ikon Pin Lokasi)
                    _buildRightFloatingIconButton(
                      icon: Icons.location_on_outlined,
                      tooltip: 'Alamat Terdekat',
                      onTap: () => _openAddressPickerSheet(context),
                    ),
                  ],
                ),
              ),

            // Roda Zoom Melengkung (Arc Dial) yang muncul saat pill zoom di-hold
            if (!_hideUiForInstantCapture)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !_showZoomWheel,
                  child: AnimatedOpacity(
                    opacity: _showZoomWheel ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    child: AnimatedSlide(
                      offset:
                          _showZoomWheel ? Offset.zero : const Offset(0, 0.25),
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: ValueListenableBuilder<double>(
                        valueListenable: _zoomNotifier,
                        builder: (_, zoomVal, __) {
                          return CameraZoomArcOverlay(
                            currentZoom: zoomVal,
                            minZoom: _effectiveMinZoom,
                            maxZoom: _maxAvailableZoom,
                            onZoomChanged: (z) {
                              _setCameraZoom(z, keepWheelOpen: true);
                            },
                            onInteractionStart: () {
                              _zoomWheelAutoHideTimer?.cancel();
                            },
                            onInteractionEnd: _scheduleZoomWheelAutoHide,
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFocusExposureOverlay(BoxConstraints constraints) {
    final raw = _focusPointLocal!;
    const double boxSize = 70.0;
    const double trackHeight = 136.0;
    const double sunSize = 24.0;
    const double gap = 14.0;
    const Color accentGold = Color(0xFFFACC15);

    final double cx =
        raw.dx.clamp(boxSize / 2 + 8, constraints.maxWidth - boxSize / 2 - 8);
    final double cy = raw.dy
        .clamp(trackHeight / 2 + 12, constraints.maxHeight - trackHeight / 2 - 12);

    // Letakkan slider matahari di kanan kotak fokus; jika terlalu dekat tepi kanan, pindah ke kiri
    final bool placeSliderRight =
        cx + boxSize / 2 + gap + 28 < constraints.maxWidth;
    final double sliderCenterX = placeSliderRight
        ? cx + boxSize / 2 + gap + 12
        : cx - boxSize / 2 - gap - 12;

    return IgnorePointer(
      child: Stack(
        children: [
          // Kotak fokus 4 sudut kuning dengan animasi mengecil halus saat diketuk
          Positioned(
            left: cx - boxSize / 2,
            top: cy - boxSize / 2,
            width: boxSize,
            height: boxSize,
            child: TweenAnimationBuilder<double>(
              key: ValueKey('focus_box_$_focusTapSeq'),
              tween: Tween<double>(begin: 1.28, end: 1.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (_, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: const CustomPaint(
                painter: _FocusBracketPainter(color: accentGold),
              ),
            ),
          ),
          // Slider kecerahan vertikal + ikon matahari 120fps (kontinu 1:1 mengikuti jari)
          Positioned(
            left: sliderCenterX - 18,
            top: cy - trackHeight / 2,
            width: 36,
            height: trackHeight,
            child: ValueListenableBuilder<bool>(
              valueListenable: _isDraggingExposureNotifier,
              builder: (_, dragging, __) {
                return ValueListenableBuilder<double>(
                  valueListenable: _exposureUiNotifier,
                  builder: (_, normalized, __) {
                    const usable = trackHeight - sunSize;
                    final sunTop = (1.0 - normalized) * usable;
                    final showLine = dragging || (normalized - 0.5).abs() >= 0.015;

                    return Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        if (showLine) ...[
                          if (sunTop > 4)
                            Positioned(
                              top: 0,
                              child: Container(
                                width: 1.4,
                                height: (sunTop - 4).clamp(0.0, trackHeight),
                                color: accentGold.withValues(alpha: 0.85),
                              ),
                            ),
                          if (sunTop + sunSize + 4 < trackHeight)
                            Positioned(
                              top: sunTop + sunSize + 4,
                              bottom: 0,
                              child: Container(
                                width: 1.4,
                                color: accentGold.withValues(alpha: 0.85),
                              ),
                            ),
                        ],
                        Positioned(
                          top: sunTop,
                          child: Transform.rotate(
                            angle: (normalized - 0.5) * math.pi * 1.6,
                            child: Container(
                              width: sunSize,
                              height: sunSize,
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.wb_sunny_rounded,
                                size: 20,
                                color: accentGold,
                                shadows: [
                                  Shadow(
                                    color: Colors.black87,
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCaptureBoundaryContent() {
    final isCentered = _activeTemplateId == 'watermark_tengah';
    return ClipRect(
      child: RepaintBoundary(
        key: _stampBoundaryKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildCameraPreviewOrBackground(),
            // Lapisan overlay transparan (dipisah dengan RepaintBoundary agar bisa
            // langsung dibakar ke video MP4 lewat Media3 Transformer).
            // RotatedBox otomatis memutar & melebarkan layout watermark saat HP miring (landscape)!
            RepaintBoundary(
              key: _watermarkOnlyBoundaryKey,
              child: RotatedBox(
                quarterTurns: _watermarkUiQuarterTurns,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Gradient bawah halus agar teks watermark selalu tajam terbaca
                    if (_activeTemplateId != 'none')
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: _isLandscapeOrientation ? 170 : 200,
                        child: IgnorePointer(
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Colors.black54],
                              ),
                            ),
                          ),
                        ),
                      ),
                    // Mini Map di Pojok Kiri Atas (peta nyata, hanya jika diaktifkan)
                    if (_showMiniMap && _activeTemplateId != 'none')
                      Positioned(
                        top: 12,
                        left: 12,
                        child: _buildMiniMapOverlay(),
                      ),
                    // Overlay Watermark (Ketuk -> Edit Tanda Air)
                    if (_activeTemplateId != 'none')
                      Positioned(
                        left: isCentered ? 16 : 14,
                        right: isCentered
                            ? 16
                            : (_isLandscapeOrientation ? 26 : 58),
                        bottom: isCentered ? 18 : 14,
                        child: GestureDetector(
                          onTap: () => _openEditTemplateSheet(context),
                          child: isCentered
                              ? Center(child: _buildLiveWatermarkContent())
                              : _buildLiveWatermarkContent(),
                        ),
                      ),
                    // Kode Foto Samping Vertikal (kode nyata, unik per foto)
                    if (_showSideVerifyCode)
                      Positioned(
                        right: 4,
                        top: 14,
                        bottom: 14,
                        child: Center(
                          child: RotatedBox(
                            quarterTurns: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              color: Colors.black45,
                              child: Text(
                                '$_codeLabel: $_nextPhotoCode',
                                style: const TextStyle(
                                  fontSize: 9,
                                  fontFamily: 'monospace',
                                  color: Colors.white70,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightFloatingIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black54,
          border: Border.all(color: Colors.white30),
        ),
        child: AnimatedRotation(
          turns: _uiIconTurns,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Icon(icon, color: Colors.white, size: 19),
        ),
      ),
    );
  }

  Widget _buildCameraPreviewOrBackground() {
    if (_capturedFreezeProvider != null) {
      return Image(
        image: _capturedFreezeProvider!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
      );
    }
    if (_pickedGalleryBackground != null) {
      return Image.file(
        _pickedGalleryBackground!,
        fit: BoxFit.cover,
        cacheWidth: 2048,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
      );
    }
    if (_isNativeUltrawideActive && _nativeUltrawideTextureId != null) {
      if (_nativeUltrawideHandlesRotation) {
        final portraitW =
            math.min(_nativeUltrawidePreviewW, _nativeUltrawidePreviewH);
        final portraitH =
            math.max(_nativeUltrawidePreviewW, _nativeUltrawidePreviewH);
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: portraitW,
              height: portraitH,
              child: Texture(textureId: _nativeUltrawideTextureId!),
            ),
          ),
        );
      }
      return ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: RotatedBox(
            quarterTurns: (_nativeUltrawideSensorOrientation ~/ 90) % 4,
            child: SizedBox(
              width: _nativeUltrawidePreviewW,
              height: _nativeUltrawidePreviewH,
              child: Texture(textureId: _nativeUltrawideTextureId!),
            ),
          ),
        ),
      );
    }
    final controller = _cameraController;
    if (controller != null && controller.value.isInitialized) {
      final previewSize = controller.value.previewSize;
      if (previewSize != null &&
          previewSize.width > 0 &&
          previewSize.height > 0) {
        // Sensor kamera di mode portrait melaporkan dimensi landscape (width > height),
        // sehingga dimensi portrait aslinya adalah (min, max) agar proporsi 100% asli (anti gepeng).
        final portraitW = math.min(previewSize.width, previewSize.height);
        final portraitH = math.max(previewSize.width, previewSize.height);
        return ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: portraitW,
              height: portraitH,
              child: CameraPreview(controller),
            ),
          ),
        );
      }
      return CameraPreview(controller);
    }
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
        ),
      ),
      child: const Center(
        child: Text(
          'Memuat Kamera...',
          style: TextStyle(
            color: Colors.white54,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }

  Widget _buildMiniMapOverlay() {
    final lat = _lat;
    final lon = _lon;
    return Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(
        color: const Color(0xFFE2E8F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: (lat == null || lon == null)
          ? const Center(
              child: Text(
                'Menunggu\nGPS...',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: Color(0xFF475569)),
              ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: FlutterMap(
                    key: ValueKey('$lat,$lon'),
                    options: MapOptions(
                      initialCenter: LatLng(lat, lon),
                      initialZoom: 17,
                      interactionOptions:
                          const InteractionOptions(flags: InteractiveFlag.none),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'id.tim.csotim',
                      ),
                    ],
                  ),
                ),
                const Center(
                  child: Icon(Icons.location_on_rounded,
                      size: 28, color: Color(0xFFDC2626)),
                ),
                const Positioned(
                  right: 3,
                  bottom: 1,
                  child: Text(
                    '© OpenStreetMap',
                    style: TextStyle(
                      fontSize: 6.5,
                      color: Color(0xFF334155),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildGrid3x3Lines() {
    return IgnorePointer(
      child: Column(
        children: List.generate(
          3,
          (_) => Expanded(
            child: Row(
              children: List.generate(
                3,
                (_) => Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white24, width: 0.5),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // RENDER WATERMARK LIVE (GAYA SIMPEL TRUTH CAMERA)
  // ===========================================================================
  TimemarkTemplateSpec? get _activeTemplateSpec {
    if (_activeTemplateId == 'none') return null;
    for (final t in kTimemarkTemplates) {
      if (t.id == _activeTemplateId) return t;
    }
    return kTimemarkTemplates.first;
  }

  String get _effectiveSubjectText {
    if (_subjectText.trim().isNotEmpty) return _subjectText.trim();
    return _activeTemplateSpec?.defaultTitle ?? '';
  }

  Widget _buildLiveWatermarkContent({bool forPreview = false}) {
    if (_activeTemplateId == 'none') {
      return const SizedBox.shrink();
    }

    final hhmm = DateFormat('HH:mm', 'id_ID').format(_now);
    final dateShort = DateFormat('EEE, dd MMM yyyy', 'id_ID').format(_now);
    final dateOnly = DateFormat('dd MMM yyyy', 'id_ID').format(_now);
    final dayName = DateFormat('EEEE', 'id_ID').format(_now);
    final scale = (forPreview ? 0.92 : 1.0) * _watermarkScale;
    final fc = _watermarkFontColor;
    final shadowColor = fc.computeLuminance() > 0.5
        ? Colors.black.withValues(alpha: 0.8)
        : Colors.white.withValues(alpha: 0.65);

    final shadows = [
      Shadow(color: shadowColor, blurRadius: 4, offset: const Offset(0, 1)),
    ];

    TextStyle bodyStyle({double size = 12.0, FontWeight weight = FontWeight.w600}) =>
        TextStyle(
          fontSize: size * scale,
          height: 1.32,
          fontWeight: weight,
          color: fc,
          shadows: shadows,
        );

    final pills = <String>[
      if (_showOfficerName && _officerName.isNotEmpty) _officerName,
      if (_showCompany && _companyName.isNotEmpty) _companyName,
      if (_showBusinessCard && _businessCardRole.isNotEmpty) _businessCardRole,
    ];

    final isCentered = _activeTemplateId == 'watermark_tengah';
    final isCardStyle = _activeTemplateId == 'patroli' ||
        _activeTemplateId == 'inspeksi' ||
        _activeTemplateId == 'lanskap' ||
        _activeTemplateId == 'serah_terima';
    final spec = _activeTemplateSpec;
    final subject = _effectiveSubjectText;
    final showSubjectLine =
        (_showSubject || (_activeTemplateId != 'catatan_lapangan' && _activeTemplateId != 'watermark_tengah')) &&
            subject.isNotEmpty;

    Widget content;

    if (isCentered) {
      // Gaya Watermark Tengah (persis 01:35 di video: jam besar di tengah + tanggal + lokasi)
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_showLogo && _logoFile != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.file(
                  _logoFile!,
                  height: 26 * scale,
                  fit: BoxFit.contain,
                  cacheHeight: 120,
                ),
              ),
            ),
          if (showSubjectLine)
            Text(
              subject,
              textAlign: TextAlign.center,
              style: bodyStyle(size: 14, weight: FontWeight.w800),
            ),
          if (_showTime)
            Text(
              hhmm,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 40 * scale,
                fontWeight: FontWeight.w700,
                color: fc,
                height: 1.05,
                letterSpacing: 1.0,
                shadows: shadows,
              ),
            ),
          if (_showDate)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '$dateOnly  •  $dayName',
                textAlign: TextAlign.center,
                style: bodyStyle(size: 12, weight: FontWeight.w700),
              ),
            ),
          if (_showAddress)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _addressText,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: bodyStyle(size: 11, weight: FontWeight.w500),
              ),
            ),
          if (_showCoordinates)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _coordinatesText,
                textAlign: TextAlign.center,
                style: bodyStyle(size: 10, weight: FontWeight.w500),
              ),
            ),
          if (_showVerifyCode)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                '$_codeLabel: $_nextPhotoCode',
                style: bodyStyle(size: 9.5, weight: FontWeight.w600),
              ),
            ),
        ],
      );
    } else if (isCardStyle && spec != null) {
      // Gaya Kartu Kerja (Patroli, Inspeksi, Lanskap & Kebersihan, Serah Terima — persis 01:12-01:15)
      Widget infoRow(IconData icon, String label, String value) {
        return Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 12 * scale, color: fc.withValues(alpha: 0.9)),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '$label: $value',
                  style: bodyStyle(size: 11.2, weight: FontWeight.w600),
                ),
              ),
            ],
          ),
        );
      }

      content = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.42),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showLogo && _logoFile != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.file(
                      _logoFile!,
                      height: 22 * scale,
                      fit: BoxFit.contain,
                      cacheHeight: 120,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Icon(spec.icon, size: 20 * scale, color: spec.accentColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    subject.isNotEmpty ? subject : spec.name,
                    style: bodyStyle(size: 16, weight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Container(
              height: 1,
              color: fc.withValues(alpha: 0.35),
            ),
            if (_showTime || _showDate)
              infoRow(
                Icons.access_time_rounded,
                'Waktu',
                [
                  if (_showDate) dateShort,
                  if (_showTime) hhmm,
                ].join(' '),
              ),
            if (_showAddress)
              infoRow(Icons.location_on_outlined, 'Lokasi', _addressText),
            if (_showCoordinates)
              infoRow(Icons.my_location_rounded, 'Koordinat', _coordinatesText),
            if (_showAltitude && _altitudeText.isNotEmpty)
              infoRow(Icons.terrain_rounded, 'Ketinggian', _altitudeText),
            if (_showOfficerName && _officerName.isNotEmpty)
              infoRow(Icons.person_outline_rounded, 'Petugas', _officerName),
            if (_showCompany && _companyName.isNotEmpty)
              infoRow(Icons.business_outlined, 'Tim/Perusahaan', _companyName),
            if (_showBusinessCard && _businessCardRole.isNotEmpty)
              infoRow(Icons.badge_outlined, 'Jabatan', _businessCardRole),
            if (_showStyledNote && _styledNoteText.isNotEmpty)
              infoRow(Icons.sticky_note_2_outlined, 'Catatan', _styledNoteText),
            if (_showCustomNotes && _customNotes.isNotEmpty)
              ..._customNotes.map(
                (n) => infoRow(
                  Icons.notes_rounded,
                  n.title.isEmpty ? 'Catatan' : n.title,
                  n.content,
                ),
              ),
            if (_showTag && _tagText.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  _tagText,
                  style: bodyStyle(size: 10.5, weight: FontWeight.w700)
                      .copyWith(color: const Color(0xFF6EE7B7)),
                ),
              ),
            if (_showVerifyCode)
              infoRow(Icons.verified_outlined, _codeLabel, _nextPhotoCode),
          ],
        ),
      );
    } else {
      // Gaya Simpel Bersih (Catatan Lapangan, Absen Masuk, Absen Pulang — persis 00:00 & 01:36)
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_showLogo && _logoFile != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.file(
                  _logoFile!,
                  height: 26 * scale,
                  fit: BoxFit.contain,
                  cacheHeight: 120,
                ),
              ),
            ),
          if (showSubjectLine) ...[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (spec != null &&
                    (_activeTemplateId == 'absen_masuk' ||
                        _activeTemplateId == 'absen_pulang')) ...[
                  Icon(spec.icon, size: 22 * scale, color: spec.accentColor),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    subject,
                    style: bodyStyle(size: 22, weight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Container(
              height: 1.4,
              width: 220,
              color: (spec?.accentColor ?? fc).withValues(alpha: 0.65),
            ),
            const SizedBox(height: 5),
          ],
          if (_showTime)
            Text('Waktu: $hhmm', style: bodyStyle(size: 12.2)),
          if (_showDate)
            Text('Tanggal: $dateShort', style: bodyStyle(size: 12.2)),
          if (_showAddress)
            Text('Lokasi: $_addressText', style: bodyStyle(size: 11.8)),
          if (_showCoordinates)
            Text(
              'Koordinat: $_coordinatesText',
              style: bodyStyle(size: 11.2, weight: FontWeight.w500),
            ),
          if (_showAltitude && _altitudeText.isNotEmpty)
            Text(
              'Ketinggian: $_altitudeText',
              style: bodyStyle(size: 11.2, weight: FontWeight.w500),
            ),
          if (_showStyledNote && _styledNoteText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                'Catatan: $_styledNoteText',
                style: bodyStyle(size: 11.5, weight: FontWeight.w700),
              ),
            ),
          if (_showCustomNotes && _customNotes.isNotEmpty)
            ..._customNotes.map(
              (n) => Text(
                '${n.title.isEmpty ? 'Catatan' : n.title}: ${n.content}',
                style: bodyStyle(size: 11.5),
              ),
            ),
          if (_showTag && _tagText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _tagText,
                style: bodyStyle(size: 11, weight: FontWeight.w700)
                    .copyWith(color: const Color(0xFF6EE7B7)),
              ),
            ),
          if (pills.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: pills
                    .map(
                      (p) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black38,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          p,
                          style: bodyStyle(size: 11, weight: FontWeight.w700),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          if (_showVerifyCode)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_circle_rounded,
                      size: 12, color: Color(0xFF34D399)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '$_codeLabel: $_nextPhotoCode',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: bodyStyle(size: 10.5, weight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return Opacity(
      opacity: _watermarkOpacity.clamp(0.2, 1.0),
      child: content,
    );
  }

  // ===========================================================================
  // PANEL KONTROL BAWAH (ALBUM LAST-CAPTURE PREVIEW | SHUTTER | TEMPLAT + FOTO/VIDEO)
  // ===========================================================================
  File? get _latestCapturedFile {
    for (final p in _capturedStampedPaths) {
      final f = File(p);
      if (f.existsSync()) return f;
    }
    return null;
  }

  void _openLastCapturePreview(BuildContext context) {
    final validPaths =
        _capturedStampedPaths.where((p) => File(p).existsSync()).toList();
    if (validPaths.isEmpty) {
      _pickPhotoFromGallery();
      return;
    }

    int currentIndex = 0;
    final pageCtrl = PageController();
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.96),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            if (validPaths.isEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (Navigator.canPop(ctx)) Navigator.pop(ctx);
              });
              return const SizedBox.shrink();
            }
            final safeIdx = currentIndex.clamp(0, validPaths.length - 1);
            final currentPath = validPaths[safeIdx];

            return Scaffold(
              backgroundColor: _surfaceBg,
              appBar: AppBar(
                backgroundColor: _surfaceBg,
                foregroundColor: _textPrimary,
                elevation: 0,
                leading: IconButton(
                  icon: Icon(Icons.close_rounded, color: _textPrimary),
                  onPressed: () => Navigator.pop(ctx),
                ),
                centerTitle: true,
                title: GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    _openVerifySheet();
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14B8A6).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.verified_user_outlined,
                            size: 14, color: Color(0xFF14B8A6)),
                        const SizedBox(width: 5),
                        Text(
                          'Verifikasi (${safeIdx + 1}/${validPaths.length})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF14B8A6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              body: PageView.builder(
                controller: pageCtrl,
                itemCount: validPaths.length,
                onPageChanged: (idx) => setDialogState(() => currentIndex = idx),
                itemBuilder: (_, idx) {
                  final itemPath = validPaths[idx];
                  if (_isVideoPath(itemPath)) {
                    return GestureDetector(
                      onTap: () => _openVideoFile(itemPath),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          FutureBuilder<Uint8List?>(
                            future: _getVideoThumbnail(itemPath),
                            builder: (_, snap) {
                              final bytes = snap.data;
                              if (bytes != null) {
                                return Center(
                                  child: Image.memory(
                                    bytes,
                                    fit: BoxFit.contain,
                                  ),
                                );
                              }
                              return const Center(
                                child: Icon(Icons.videocam_rounded,
                                    size: 56, color: Colors.white54),
                              );
                            },
                          ),
                          Center(
                            child: Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: Colors.white, width: 2.5),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                size: 42,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 18,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Text(
                                  'Ketuk untuk putar video',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 4.5,
                    child: Center(
                      child: Image.file(
                        File(itemPath),
                        fit: BoxFit.contain,
                      ),
                    ),
                  );
                },
              ),
              bottomNavigationBar: SafeArea(
                top: false,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _surfaceBg,
                    border: Border(top: BorderSide(color: _borderCol)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      if (_isVideoPath(currentPath))
                        InkWell(
                          onTap: () => _openVideoFile(currentPath),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.play_circle_outline_rounded,
                                  color: _textPrimary, size: 22),
                              const SizedBox(height: 3),
                              Text('Putar',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: _textPrimary,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        )
                      else
                        InkWell(
                          onTap: () {
                            Navigator.pop(ctx);
                            setState(() {
                              _pickedGalleryBackground = File(currentPath);
                            });
                          },
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.camera_alt_outlined,
                                  color: _textPrimary, size: 22),
                              const SizedBox(height: 3),
                              Text('Pakai',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: _textPrimary,
                                      fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          _pickPhotoFromGallery();
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.photo_library_outlined,
                                color: _textPrimary, size: 22),
                            const SizedBox(height: 3),
                            Text('Galeri HP',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: _textPrimary,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      InkWell(
                        onTap: () async {
                          try {
                            final f = File(currentPath);
                            if (await f.exists()) await f.delete();
                          } catch (_) {}
                          setState(() {
                            _capturedStampedPaths.remove(currentPath);
                          });
                          setDialogState(() {
                            validPaths.removeAt(safeIdx);
                            if (currentIndex >= validPaths.length &&
                                validPaths.isNotEmpty) {
                              currentIndex = validPaths.length - 1;
                            }
                          });
                          _saveSettings();
                        },
                        child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.delete_outline_rounded,
                                color: Color(0xFFEF4444), size: 22),
                            SizedBox(height: 3),
                            Text('Hapus',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFEF4444),
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(pageCtrl.dispose);
  }

  Widget _buildBottomControlPanel(BuildContext context) {
    final latestFile = _latestCapturedFile;

    return Container(
      color: _surfaceBg,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Baris Album (Preview Last Capture) | Shutter | Templat
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              // Album + Thumbnail Last Capture langsung terlihat tanpa buka album
              GestureDetector(
                key: const ValueKey('camera_album_preview_btn'),
                onTap: () => _openLastCapturePreview(context),
                onLongPress: _pickPhotoFromGallery,
                child: Column(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: _cardBg,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: latestFile != null
                                  ? const Color(0xFF14B8A6)
                                  : _borderCol,
                              width: latestFile != null ? 2 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: latestFile != null
                              ? (_isVideoPath(latestFile.path)
                                  ? Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        FutureBuilder<Uint8List?>(
                                          future:
                                              _getVideoThumbnail(latestFile.path),
                                          builder: (_, snap) {
                                            final bytes = snap.data;
                                            if (bytes != null) {
                                              return Image.memory(
                                                bytes,
                                                fit: BoxFit.cover,
                                              );
                                            }
                                            return Icon(
                                              Icons.videocam_rounded,
                                              color: _textPrimary,
                                              size: 20,
                                            );
                                          },
                                        ),
                                        Center(
                                          child: Container(
                                            padding: const EdgeInsets.all(2),
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.6),
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                              Icons.play_arrow_rounded,
                                              color: Colors.white,
                                              size: 16,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : Image.file(
                                      latestFile,
                                      fit: BoxFit.cover,
                                      cacheWidth: 160,
                                      errorBuilder: (_, __, ___) => Icon(
                                        Icons.photo_library_outlined,
                                        color: _textPrimary,
                                        size: 20,
                                      ),
                                    ))
                              : Icon(
                                  Icons.photo_library_outlined,
                                  color: _textPrimary,
                                  size: 21,
                                ),
                        ),
                        if (_capturedStampedPaths.length > 1)
                          Positioned(
                            right: -5,
                            top: -5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF14B8A6),
                                borderRadius: BorderRadius.circular(99),
                                border:
                                    Border.all(color: _surfaceBg, width: 1.5),
                              ),
                              child: Text(
                                '${_capturedStampedPaths.length}',
                                style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Foto Lokal',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _textPrimary,
                      ),
                    ),
                  ],
                ),
              ),

              // Tombol Shutter Bulat (Teal untuk Foto, Merah untuk Video, Kotak saat Merekam)
              GestureDetector(
                onTap: _captureAndStampPhoto,
                child: Container(
                  width: 68,
                  height: 68,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _bottomMode == TimemarkBottomMode.video
                          ? (_isRecordingVideo
                              ? const Color(0xFFEF4444)
                              : _textPrimary)
                          : const Color(0xFF14B8A6),
                      width: 3.5,
                    ),
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: _isRecordingVideo ? 26 : 54,
                      height: _isRecordingVideo ? 26 : 54,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                            _isRecordingVideo ? 7 : 27),
                        color: _bottomMode == TimemarkBottomMode.video
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF14B8A6),
                      ),
                    ),
                  ),
                ),
              ),

              // Templat
              GestureDetector(
                key: const ValueKey('camera_template_btn'),
                onTap: () => _openTemplateGallerySheet(context),
                child: Column(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _cardBg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: _borderCol),
                      ),
                      child: Icon(Icons.grid_view_rounded,
                          color: _textPrimary, size: 21),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Templat',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),
          // 2 Tab Mode Bawah: Foto | Video
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildBottomModeTab(TimemarkBottomMode.foto, 'Foto'),
              const SizedBox(width: 28),
              _buildBottomModeTab(TimemarkBottomMode.video, 'Video'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomModeTab(TimemarkBottomMode mode, String label) {
    final active = _bottomMode == mode;
    return GestureDetector(
      onTap: () async {
        if (_isRecordingVideo || _bottomMode == mode) return;
        if (_isNativeUltrawideActive) {
          await _exitNativeUltrawideMode();
          _currentZoom = 1.0;
          _zoomNotifier.value = 1.0;
        }
        if (!mounted) return;
        setState(() => _bottomMode = mode);
        _saveSettings();
        // Re-inisialisasi kamera agar mode Video punya izin audio & preset video optimal
        _initCamera(_selectedCameraIndex, targetZoom: _currentZoom);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? _textPrimary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? _textPrimary : _textSecondary,
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // DRAWER KIRI (VERIFIKASI, MODE GELAP, GRID 3X3, KODE FOTO SAMPING)
  // ===========================================================================
  Widget _buildLeftDrawer(BuildContext context) {
    return Drawer(
      backgroundColor: _barBg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _officerName.isEmpty ? 'Pengaturan' : _officerName,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _textPrimary,
                ),
              ),
              if (_companyName.isNotEmpty)
                Text(
                  _companyName,
                  style: TextStyle(fontSize: 12, color: _textSecondary),
                ),
              const Divider(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.verified_outlined, color: _textPrimary),
                title: Text(
                  'Verifikasi Kode Foto',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _openVerifySheet();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Mode Gelap (Dark Mode)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                value: _isDark,
                onChanged: (_) => appThemeController.toggleTheme(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Grid Potret (3x3)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                value: _showGrid3x3,
                onChanged: (v) {
                  setState(() => _showGrid3x3 = v);
                  _saveSettings();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Kode Foto (Samping)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                value: _showSideVerifyCode,
                onChanged: (v) {
                  setState(() => _showSideVerifyCode = v);
                  _saveSettings();
                },
              ),
              const Spacer(),
              if (_cachedLensInfo?['debugSummary'] != null) ...[
                const Divider(height: 16),
                Text(
                  'Info Lensa HP',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: _textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _cachedLensInfo!['debugSummary'].toString(),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    color: _textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // BOTTOM SHEETS: EDIT TEMPLATE, EDIT CEPAT, ALAMAT TERDEKAT, & GALERI TEMPLAT
  // ===========================================================================
  Future<void> _promptSingleFieldEdit({
    required String title,
    required String initialValue,
    required String hint,
    required ValueChanged<String> onConfirm,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    await showDialog(
      context: context,
      builder: (dCtx) {
        return Theme(
          data: _sheetTheme,
          child: AlertDialog(
            backgroundColor: _surfaceBg,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _textPrimary,
              ),
            ),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              style: TextStyle(color: _textPrimary),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(color: _textSecondary),
                filled: true,
                fillColor: _cardBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: Text('Batal', style: TextStyle(color: _textSecondary)),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF14B8A6),
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  onConfirm(ctrl.text.trim());
                  Navigator.pop(dCtx);
                },
                child: const Text('Konfirmasi',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openEditTemplateSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surfaceBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            void updateBoth(VoidCallback fn) {
              setState(fn);
              setModalState(() {});
              _saveSettings();
            }

            Widget toggleRow({
              required String label,
              required bool enabled,
              required ValueChanged<bool> onToggle,
              String? valuePreview,
              VoidCallback? onEditTap,
            }) {
              return InkWell(
                onTap: onEditTap ?? () => onToggle(!enabled),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => onToggle(!enabled),
                        child: Icon(
                          enabled
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color: enabled
                              ? const Color(0xFF14B8A6)
                              : _borderCol,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: _textPrimary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          valuePreview ?? (enabled ? 'Aktif' : 'Tersembunyi'),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: _textSecondary,
                          ),
                        ),
                      ),
                      if (onEditTap != null) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.chevron_right_rounded,
                            size: 18, color: _textSecondary),
                      ],
                    ],
                  ),
                ),
              );
            }

            final hhmm = DateFormat('HH:mm', 'id_ID').format(_now);
            final dateShort =
                DateFormat('EEE, dd MMM yyyy', 'id_ID').format(_now);

            return Theme(
              data: _sheetTheme,
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.85,
                maxChildSize: 0.94,
                builder: (_, scrollController) {
                  return Column(
                    children: [
                      // Header: X | Edit tanda air | Simpan
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 16, 8),
                        child: Row(
                          children: [
                            IconButton(
                              icon: Icon(Icons.close_rounded,
                                  color: _textPrimary),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                            Expanded(
                              child: Text(
                                'Edit tanda air',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: _textPrimary,
                                ),
                              ),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF14B8A6),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () {
                                _saveSettings();
                                Navigator.pop(ctx);
                              },
                              child: const Text('Simpan',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),

                      // Live Preview Box (Persis 00:54 Truth Camera)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.symmetric(horizontal: 16),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF334155),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: _activeTemplateId == 'watermark_tengah'
                            ? Center(
                                child: _buildLiveWatermarkContent(
                                    forPreview: true),
                              )
                            : _buildLiveWatermarkContent(forPreview: true),
                      ),

                      const SizedBox(height: 8),

                      // Daftar Toggle + Kontrol Transparansi, Ukuran, Warna Font
                      Expanded(
                        child: ListView(
                          controller: scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                          children: [
                            toggleRow(
                              label: 'Subjek',
                              enabled: _showSubject ||
                                  (_activeTemplateId != 'catatan_lapangan' &&
                                      _activeTemplateId != 'watermark_tengah'),
                              valuePreview: _effectiveSubjectText.isEmpty
                                  ? 'Ketuk untuk isi'
                                  : _effectiveSubjectText,
                              onToggle: (v) =>
                                  updateBoth(() => _showSubject = v),
                              onEditTap: () async {
                                await _promptSingleFieldEdit(
                                  title: 'Subjek / Judul',
                                  initialValue: _effectiveSubjectText,
                                  hint: 'mis. Absen Masuk / Area Taman',
                                  onConfirm: (val) => updateBoth(() {
                                    _subjectText = val;
                                    _showSubject = val.isNotEmpty;
                                  }),
                                );
                              },
                            ),
                            toggleRow(
                              label: 'Waktu',
                              enabled: _showTime,
                              valuePreview: hhmm,
                              onToggle: (v) => updateBoth(() => _showTime = v),
                            ),
                            toggleRow(
                              label: 'Tanggal',
                              enabled: _showDate,
                              valuePreview: dateShort,
                              onToggle: (v) => updateBoth(() => _showDate = v),
                            ),
                            toggleRow(
                              label: 'Lokasi',
                              enabled: _showAddress,
                              valuePreview: _addressText,
                              onToggle: (v) =>
                                  updateBoth(() => _showAddress = v),
                              onEditTap: () {
                                Navigator.pop(ctx);
                                _openAddressPickerSheet(context);
                              },
                            ),
                            toggleRow(
                              label: 'Koordinat',
                              enabled: _showCoordinates,
                              valuePreview: _coordinatesText,
                              onToggle: (v) =>
                                  updateBoth(() => _showCoordinates = v),
                            ),
                            toggleRow(
                              label: 'Ketinggian',
                              enabled: _showAltitude,
                              valuePreview: _altitudeText.isEmpty
                                  ? 'Otomatis dari GPS'
                                  : _altitudeText,
                              onToggle: (v) =>
                                  updateBoth(() => _showAltitude = v),
                            ),
                            toggleRow(
                              label: 'Peta Mini',
                              enabled: _showMiniMap,
                              onToggle: (v) =>
                                  updateBoth(() => _showMiniMap = v),
                            ),
                            toggleRow(
                              label: _codeLabel,
                              enabled: _showVerifyCode,
                              valuePreview: _nextPhotoCode,
                              onToggle: (v) =>
                                  updateBoth(() => _showVerifyCode = v),
                            ),
                            toggleRow(
                              label: 'Petugas / Nama',
                              enabled: _showOfficerName,
                              valuePreview: _officerName.isEmpty
                                  ? 'Kosong (ketuk isi)'
                                  : _officerName,
                              onToggle: (v) =>
                                  updateBoth(() => _showOfficerName = v),
                              onEditTap: () async {
                                await _promptSingleFieldEdit(
                                  title: 'Nama Petugas',
                                  initialValue: _officerName,
                                  hint: 'Nama Anda',
                                  onConfirm: (val) => updateBoth(() {
                                    _officerName = val;
                                    _showOfficerName = val.isNotEmpty;
                                  }),
                                );
                              },
                            ),
                            toggleRow(
                              label: 'Perusahaan / Tim',
                              enabled: _showCompany,
                              valuePreview: _companyName.isEmpty
                                  ? 'Kosong (ketuk isi)'
                                  : _companyName,
                              onToggle: (v) =>
                                  updateBoth(() => _showCompany = v),
                              onEditTap: () async {
                                await _promptSingleFieldEdit(
                                  title: 'Perusahaan / Tim',
                                  initialValue: _companyName,
                                  hint: 'Nama perusahaan atau tim',
                                  onConfirm: (val) => updateBoth(() {
                                    _companyName = val;
                                    _showCompany = val.isNotEmpty;
                                  }),
                                );
                              },
                            ),
                            toggleRow(
                              label: 'Catatan',
                              enabled: _showStyledNote,
                              valuePreview: _styledNoteText.isEmpty
                                  ? 'Kosong (ketuk isi)'
                                  : _styledNoteText,
                              onToggle: (v) =>
                                  updateBoth(() => _showStyledNote = v),
                              onEditTap: () async {
                                await _promptSingleFieldEdit(
                                  title: 'Catatan',
                                  initialValue: _styledNoteText,
                                  hint: 'mis. Area Lantai 2 bersih',
                                  onConfirm: (val) => updateBoth(() {
                                    _styledNoteText = val;
                                    _showStyledNote = val.isNotEmpty;
                                  }),
                                );
                              },
                            ),
                            toggleRow(
                              label: 'Tag',
                              enabled: _showTag,
                              valuePreview: _tagText.isEmpty
                                  ? 'Kosong (ketuk isi)'
                                  : _tagText,
                              onToggle: (v) => updateBoth(() => _showTag = v),
                              onEditTap: () async {
                                await _promptSingleFieldEdit(
                                  title: 'Tag',
                                  initialValue: _tagText,
                                  hint: '#area #proyek',
                                  onConfirm: (val) => updateBoth(() {
                                    _tagText = val;
                                    _showTag = val.isNotEmpty;
                                  }),
                                );
                              },
                            ),
                            toggleRow(
                              label: 'Logo',
                              enabled: _showLogo,
                              valuePreview: _logoFile == null
                                  ? 'Pilih dari galeri'
                                  : 'Terpasang',
                              onToggle: (v) async {
                                if (v && _logoFile == null) {
                                  await _pickLogo();
                                  if (_logoFile == null) return;
                                }
                                updateBoth(() => _showLogo = v);
                              },
                              onEditTap: () async {
                                await _pickLogo();
                                if (_logoFile != null) {
                                  updateBoth(() => _showLogo = true);
                                }
                              },
                            ),

                            Divider(height: 22, color: _borderCol),

                            // Transparansi (persis 00:54)
                            Row(
                              children: [
                                const Icon(Icons.opacity_rounded,
                                    size: 18, color: Color(0xFF14B8A6)),
                                const SizedBox(width: 8),
                                Text(
                                  'Transparansi',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary,
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _watermarkOpacity.clamp(0.2, 1.0),
                                    min: 0.2,
                                    max: 1.0,
                                    activeColor: const Color(0xFF14B8A6),
                                    onChanged: (v) => updateBoth(
                                        () => _watermarkOpacity = v),
                                  ),
                                ),
                                SizedBox(
                                  width: 38,
                                  child: Text(
                                    '${(_watermarkOpacity * 100).round()}%',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            // Ukuran (persis 00:54)
                            Row(
                              children: [
                                const Icon(Icons.format_size_rounded,
                                    size: 18, color: Color(0xFF14B8A6)),
                                const SizedBox(width: 8),
                                Text(
                                  'Ukuran',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary,
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _watermarkScale.clamp(0.6, 1.4),
                                    min: 0.6,
                                    max: 1.4,
                                    activeColor: const Color(0xFF14B8A6),
                                    onChanged: (v) =>
                                        updateBoth(() => _watermarkScale = v),
                                  ),
                                ),
                                SizedBox(
                                  width: 38,
                                  child: Text(
                                    '${(_watermarkScale * 100).round()}%',
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            const SizedBox(height: 6),

                            // Warna Font (persis 00:54)
                            Row(
                              children: [
                                const Icon(Icons.text_fields_rounded,
                                    size: 18, color: Color(0xFF14B8A6)),
                                const SizedBox(width: 8),
                                Text(
                                  'Warna Font',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary,
                                  ),
                                ),
                                const Spacer(),
                                ...kWatermarkFontColors.map((c) {
                                  final sel = _watermarkFontColor.toARGB32() ==
                                      c.toARGB32();
                                  return GestureDetector(
                                    onTap: () => updateBoth(
                                        () => _watermarkFontColor = c),
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      margin: const EdgeInsets.only(left: 6),
                                      decoration: BoxDecoration(
                                        color: c,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: sel
                                              ? const Color(0xFF14B8A6)
                                              : _borderCol,
                                          width: sel ? 2.8 : 1.2,
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _pickLogo() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    setState(() => _logoFile = File(picked.path));
    _saveSettings();
  }

  /// Alamat: ambil ulang dari GPS atau ketik manual bila GPS tidak akurat
  /// (mis. di dalam gedung/basement).
  void _openAddressPickerSheet(BuildContext context) {
    final addrCtrl = TextEditingController(
        text: _addressText.startsWith('Mencari') ? '' : _addressText);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surfaceBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Theme(
          data: _sheetTheme,
          child: Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lokasi',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _coordinatesText,
                style: TextStyle(fontSize: 11, color: _textSecondary),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    setState(() => _addressText = 'Mencari lokasi GPS...');
                    _refreshLiveGpsLocation();
                  },
                  icon: const Icon(Icons.my_location_rounded),
                  label: const Text('Ambil ulang dari GPS'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: addrCtrl,
                maxLines: 3,
                style: TextStyle(color: _textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Ubah alamat manual (opsional)',
                  hintText: 'Ketik alamat bila GPS kurang akurat',
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    final v = addrCtrl.text.trim();
                    if (v.isNotEmpty) setState(() => _addressText = v);
                    Navigator.pop(ctx);
                  },
                  child: const Text('Simpan alamat'),
                ),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  /// Verifikasi LOKAL: mencocokkan kode / berkas foto dengan riwayat foto
  /// yang dibuat aplikasi ini di HP ini. Bukan bukti anti-manipulasi bagi
  /// pihak ketiga (itu butuh server).
  void _openVerifySheet() {
    final codeCtrl = TextEditingController();
    PhotoRecord? result;
    String? message;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surfaceBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setSheet) {
          Future<void> verifyCode() async {
            final r = await PhotoCodeService.findByCode(codeCtrl.text);
            setSheet(() {
              result = r;
              message = r == null
                  ? 'Kode tidak ditemukan di riwayat HP ini.'
                  : null;
            });
          }

          Future<void> verifyFile() async {
            final picked = await _picker.pickImage(source: ImageSource.gallery);
            if (picked == null) return;
            final r = await PhotoCodeService.findByFile(picked.path);
            setSheet(() {
              result = r;
              message = r == null
                  ? 'Foto tidak cocok dengan riwayat HP ini. Foto yang sudah dikirim lewat WhatsApp berubah (dikompres), cek memakai kodenya.'
                  : null;
            });
          }

          final r = result;
          final verifyCardBg =
              _isDark ? const Color(0xFF064E3B) : const Color(0xFFECFDF5);
          final verifyTitleCol =
              _isDark ? const Color(0xFF6EE7B7) : const Color(0xFF065F46);
          final verifyCodeCol =
              _isDark ? const Color(0xFFA7F3D0) : const Color(0xFF064E3B);
          final verifyBodyCol =
              _isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
          final errorCol =
              _isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C);

          return Theme(
            data: _sheetTheme,
            child: Padding(
            padding: EdgeInsets.fromLTRB(
                16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Verifikasi Kode Foto',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: _textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Mencocokkan dengan riwayat foto yang dibuat di HP ini saja.',
                    style: TextStyle(fontSize: 11, color: _textSecondary),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    style: TextStyle(
                        color: _textPrimary, fontFamily: 'monospace'),
                    decoration: const InputDecoration(
                      labelText: 'Kode Foto (14 karakter)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: verifyCode,
                          child: const Text('Cek kode'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: verifyFile,
                          child: const Text('Pilih foto'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (message != null)
                    Text(message!,
                        style: TextStyle(fontSize: 12, color: errorCol)),
                  if (r != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: verifyCardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Ditemukan di riwayat HP ini',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: verifyTitleCol)),
                          const SizedBox(height: 6),
                          Text('Kode: ${r.code}',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                  color: verifyCodeCol)),
                          Text(
                              'Waktu: ${DateFormat('dd MMM yyyy HH:mm:ss', 'id_ID').format(r.capturedAt)}',
                              style: TextStyle(
                                  fontSize: 12, color: verifyBodyCol)),
                          if (r.latitude != null && r.longitude != null)
                            Text(
                                'Koordinat: ${r.latitude!.toStringAsFixed(6)}, ${r.longitude!.toStringAsFixed(6)}',
                                style: TextStyle(
                                    fontSize: 12, color: verifyBodyCol)),
                          if (r.address.isNotEmpty)
                            Text('Alamat: ${r.address}',
                                style: TextStyle(
                                    fontSize: 12, color: verifyBodyCol)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          );
        });
      },
    );
  }


  void _openTemplateGallerySheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _surfaceBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final isNoWatermark = _activeTemplateId == 'none';
            return Theme(
              data: _sheetTheme,
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: MediaQuery.of(ctx).size.height * 0.56,
                  child: Column(
                    children: [
                      // Header: Tombol Tanpa Watermark (⊘) | "Templat" | Tutup
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Tanpa Watermark',
                              icon: Icon(
                                Icons.do_not_disturb_alt_rounded,
                                color: isNoWatermark
                                    ? const Color(0xFF14B8A6)
                                    : _textSecondary,
                                size: 22,
                              ),
                              onPressed: () {
                                setState(() => _activeTemplateId = 'none');
                                setModalState(() {});
                                _saveSettings();
                              },
                            ),
                            Expanded(
                              child: Text(
                                'Templat',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: _textPrimary,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: Icon(Icons.close_rounded,
                                  color: _textSecondary, size: 22),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: _borderCol),
                      Expanded(
                        child: GridView.builder(
                          padding: const EdgeInsets.all(14),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 1.32,
                          ),
                          itemCount: kTimemarkTemplates.length,
                          itemBuilder: (_, idx) {
                            final tpl = kTimemarkTemplates[idx];
                            final active = tpl.id == _activeTemplateId;
                            return GestureDetector(
                              onTap: () {
                                if (active) {
                                  Navigator.pop(ctx);
                                  _openEditTemplateSheet(context);
                                } else {
                                  setState(() {
                                    _activeTemplateId = tpl.id;
                                    _accentColor = tpl.accentColor;
                                  });
                                  setModalState(() {});
                                  _saveSettings();
                                }
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: _isDark
                                            ? const Color(0xFF1E293B)
                                            : const Color(0xFF475569),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: active
                                              ? const Color(0xFF14B8A6)
                                              : _borderCol,
                                          width: active ? 2.5 : 1,
                                        ),
                                      ),
                                      child: Stack(
                                        children: [
                                          // Mini wireframe preview gaya Truth Camera
                                          Column(
                                            crossAxisAlignment:
                                                tpl.id == 'watermark_tengah'
                                                    ? CrossAxisAlignment.center
                                                    : CrossAxisAlignment.start,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              if (tpl.id == 'watermark_tengah')
                                                const Center(
                                                  child: Text(
                                                    '20:17',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 18,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                )
                                              else
                                                Row(
                                                  children: [
                                                    Icon(tpl.icon,
                                                        size: 13,
                                                        color: Colors.white),
                                                    const SizedBox(width: 4),
                                                    Expanded(
                                                      child: Text(
                                                        tpl.defaultTitle
                                                                .isNotEmpty
                                                            ? tpl.defaultTitle
                                                            : tpl.name,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              const SizedBox(height: 5),
                                              Text(
                                                tpl.description,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign:
                                                    tpl.id == 'watermark_tengah'
                                                        ? TextAlign.center
                                                        : TextAlign.left,
                                                style: const TextStyle(
                                                  color: Colors.white70,
                                                  fontSize: 8.5,
                                                  height: 1.25,
                                                ),
                                              ),
                                            ],
                                          ),
                                          // Tombol Edit overlay saat template aktif (persis 01:10)
                                          if (active)
                                            Center(
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.72),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(Icons.edit_outlined,
                                                        size: 13,
                                                        color: Colors.white),
                                                    SizedBox(width: 4),
                                                    Text(
                                                      'Edit',
                                                      style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          if (active)
                                            const Positioned(
                                              right: 0,
                                              bottom: 0,
                                              child: Icon(
                                                Icons.check_circle_rounded,
                                                size: 16,
                                                color: Color(0xFF14B8A6),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    tpl.name,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: active
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: active
                                          ? const Color(0xFF14B8A6)
                                          : _textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _FocusBracketPainter extends CustomPainter {
  final Color color;
  const _FocusBracketPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    const double len = 14.0;
    final w = size.width;
    final h = size.height;

    final path = ui.Path()
      // Kiri atas
      ..moveTo(0, len)
      ..lineTo(0, 0)
      ..lineTo(len, 0)
      // Kanan atas
      ..moveTo(w - len, 0)
      ..lineTo(w, 0)
      ..lineTo(w, len)
      // Kanan bawah
      ..moveTo(w, h - len)
      ..lineTo(w, h)
      ..lineTo(w - len, h)
      // Kiri bawah
      ..moveTo(len, h)
      ..lineTo(0, h)
      ..lineTo(0, h - len)
      // Tanda tick tengah 4 sisi halus
      ..moveTo(w / 2, 0)
      ..lineTo(w / 2, 4)
      ..moveTo(w / 2, h)
      ..lineTo(w / 2, h - 4)
      ..moveTo(0, h / 2)
      ..lineTo(4, h / 2)
      ..moveTo(w, h / 2)
      ..lineTo(w - 4, h / 2);

    canvas.drawPath(path, shadowPaint);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _FocusBracketPainter oldDelegate) =>
      oldDelegate.color != color;
}
