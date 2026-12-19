import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Format angka zoom untuk chip/label:
/// - 0.6 -> "0.6" (atau "0.6×")
/// - 1.0 -> "1" (atau "1×")
/// - 2.7 -> "2.7" (atau "2.7×")
String formatZoomLabel(double zoom, {bool withX = false}) {
  final String numStr;
  if (zoom >= 10.0) {
    numStr = zoom == zoom.roundToDouble()
        ? zoom.round().toString()
        : zoom.toStringAsFixed(1);
  } else if ((zoom - zoom.roundToDouble()).abs() < 0.05) {
    numStr = zoom.round().toString();
  } else {
    numStr = zoom.toStringAsFixed(1);
  }
  return withX ? '$numStr×' : numStr;
}

/// Menghitung daftar preset zoom horizontal (dari kecil ke besar) sesuai hardware HP.
List<double> buildHardwareZoomPresets({
  required double minZoom,
  required double maxZoom,
  required bool isFrontCamera,
  required bool hasUltrawideBackLens,
  double ultrawidePresetZoom = 0.6,
}) {
  final presets = <double>[];

  if (!isFrontCamera) {
    if (minZoom < 0.95) {
      presets.add(double.parse(minZoom.toStringAsFixed(1)));
    } else if (hasUltrawideBackLens) {
      presets.add(double.parse(ultrawidePresetZoom.clamp(0.5, 0.8).toStringAsFixed(1)));
    }
  }

  presets.add(1.0);

  if (isFrontCamera) {
    if (maxZoom >= 2.0) presets.add(2.0);
    return presets;
  }

  if (maxZoom >= 2.0) presets.add(2.0);
  if (maxZoom >= 5.0) {
    presets.add(5.0);
  } else if (maxZoom >= 3.0) {
    presets.add(3.0);
  }
  if (maxZoom >= 10.0) presets.add(10.0);

  return presets;
}

/// Menghitung titik-titik angka major pada roda zoom melengkung (arc dial)
/// agar selalu proporsional terhadap rentang zoom asli masing-masing HP.
List<double> buildArcMajorStops(double minZoom, double maxZoom) {
  final safeMin = minZoom.clamp(0.3, 1.0);
  final safeMax = math.max(maxZoom, safeMin + 0.5);

  final candidates = <double>[
    safeMin,
    if (safeMin < 0.95) 1.0,
    2.0,
    3.0,
    5.0,
    10.0,
    20.0,
    30.0,
    50.0,
    60.0,
    100.0,
    120.0,
    safeMax.floorToDouble(),
  ];

  final stops = <double>[];
  final logRange = math.log(safeMax / safeMin);

  for (final c in candidates) {
    if (c < safeMin - 0.01 || c > safeMax + 0.01) continue;
    final val = c.clamp(safeMin, safeMax);
    if (stops.isEmpty) {
      stops.add(val);
      continue;
    }
    // Pastikan jarak logaritmik antar label cukup lega agar tidak bertumpuk
    final prev = stops.last;
    final dist = logRange > 0 ? math.log(val / prev) / logRange : 0.0;
    if (dist >= 0.095 || (val == 1.0 && prev < 0.95)) {
      stops.add(val);
    }
  }

  // Pastikan batas maksimal masuk jika jaraknya cukup jauh dari stop terakhir
  final roundedMax = safeMax >= 10
      ? safeMax.floorToDouble()
      : double.parse(safeMax.toStringAsFixed(1));
  if (stops.isNotEmpty &&
      roundedMax > stops.last &&
      (logRange > 0 ? math.log(roundedMax / stops.last) / logRange : 0.0) >=
          0.08) {
    stops.add(roundedMax);
  }

  return stops;
}

/// Overlay roda zoom melengkung (Arc Dial) yang muncul saat pill zoom di-hold.
/// Diletakkan di bagian bawah viewfinder.
class CameraZoomArcOverlay extends StatelessWidget {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final ValueChanged<double> onZoomChanged;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  const CameraZoomArcOverlay({
    super.key,
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.onZoomChanged,
    required this.onInteractionStart,
    required this.onInteractionEnd,
  });

  double _zoomToProgress(double zoom) {
    final safeMin = math.max(0.3, minZoom);
    final safeMax = math.max(safeMin + 0.1, maxZoom);
    final clamped = zoom.clamp(safeMin, safeMax);
    return (math.log(clamped / safeMin) / math.log(safeMax / safeMin))
        .clamp(0.0, 1.0);
  }

  double _progressToZoom(double progress) {
    final safeMin = math.max(0.3, minZoom);
    final safeMax = math.max(safeMin + 0.1, maxZoom);
    final t = progress.clamp(0.0, 1.0);
    return (safeMin * math.pow(safeMax / safeMin, t)).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final stops = buildArcMajorStops(minZoom, maxZoom);
    final progress = _zoomToProgress(currentZoom);

    return GestureDetector(
      key: const ValueKey('camera_zoom_arc_wheel'),
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => onInteractionStart(),
      onHorizontalDragUpdate: (details) {
        // Geser ke kiri = zoom in (roda berputar berlawanan arah jarum jam, sama persis video)
        // Geser ke kanan = zoom out
        const double pixelsForFullRange = 360.0;
        final deltaProgress = -details.delta.dx / pixelsForFullRange;
        final nextProgress = (progress + deltaProgress).clamp(0.0, 1.0);
        final nextZoom = _progressToZoom(nextProgress);
        onZoomChanged(nextZoom);
      },
      onHorizontalDragEnd: (_) => onInteractionEnd(),
      child: SizedBox(
        height: 118,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            CustomPaint(
              size: const Size(double.infinity, 118),
              painter: _ZoomArcWheelPainter(
                currentZoom: currentZoom,
                minZoom: math.max(0.3, minZoom),
                maxZoom: math.max(minZoom + 0.1, maxZoom),
                majorStops: stops,
              ),
            ),
            // Indikator angka zoom live tepat di bawah jarum tengah
            Positioned(
              top: 24,
              child: IgnorePointer(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    formatZoomLabel(currentZoom, withX: true),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoomArcWheelPainter extends CustomPainter {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final List<double> majorStops;

  _ZoomArcWheelPainter({
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.majorStops,
  });

  double _zoomToT(double z) {
    final clamped = z.clamp(minZoom, maxZoom);
    return (math.log(clamped / minZoom) / math.log(maxZoom / minZoom))
        .clamp(0.0, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    // Radius besar agar lengkungan setengah lingkaran terlihat elegan seperti kamera native
    final radius = math.max(size.width * 0.62, 210.0);
    final cy = radius + 8.0;
    final center = Offset(cx, cy);

    // 1. Latar kubah gelap semi-transparan berbentuk busur
    final domePath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height));

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: 0.68),
          Colors.black.withValues(alpha: 0.88),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(domePath, fillPaint);

    // Garis tepi busur atas yang tipis & rapi
    final rimPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(center, radius, rimPaint);

    // 2. Rentang sudut untuk seluruh skala zoom (sekitar 96 derajat total)
    const double totalSpanRad = 1.65;
    final double currentT = _zoomToT(currentZoom);

    // Gambar tick halus (minor ticks) di sepanjang rentang zoom
    const int totalTicks = 60;
    final minorTickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;

    final majorTickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i <= totalTicks; i++) {
      final tickT = i / totalTicks;
      final angle = -math.pi / 2 + (tickT - currentT) * totalSpanRad;
      // Hanya gambar tick yang masih terlihat di area atas kubah
      if (angle < -math.pi + 0.15 || angle > -0.15) continue;

      final isEveryFifth = i % 5 == 0;
      final tickLen = isEveryFifth ? 11.0 : 6.5;
      final outerR = radius - 4.0;
      final innerR = outerR - tickLen;

      final p1 = Offset(
        cx + outerR * math.cos(angle),
        cy + outerR * math.sin(angle),
      );
      final p2 = Offset(
        cx + innerR * math.cos(angle),
        cy + innerR * math.sin(angle),
      );
      canvas.drawLine(p1, p2, minorTickPaint);
    }

    // Gambar major stops (tick tebal + teks angka mengikuti kelengkungan roda)
    for (final stop in majorStops) {
      final stopT = _zoomToT(stop);
      final angle = -math.pi / 2 + (stopT - currentT) * totalSpanRad;
      if (angle < -math.pi + 0.12 || angle > -0.12) continue;

      final outerR = radius - 3.0;
      final innerR = outerR - 15.0;
      final p1 = Offset(
        cx + outerR * math.cos(angle),
        cy + outerR * math.sin(angle),
      );
      final p2 = Offset(
        cx + innerR * math.cos(angle),
        cy + innerR * math.sin(angle),
      );
      canvas.drawLine(p1, p2, majorTickPaint);

      // Jangan gambar angka jika terlalu dekat dengan badge angka live di tengah atas
      final angleFromTop = (angle - (-math.pi / 2)).abs();
      if (angleFromTop < 0.13) continue;

      final label = formatZoomLabel(stop);
      final textPainter = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final labelR = innerR - 14.0;
      final lx = cx + labelR * math.cos(angle);
      final ly = cy + labelR * math.sin(angle);

      canvas.save();
      canvas.translate(lx, ly);
      canvas.rotate(angle + math.pi / 2);
      textPainter.paint(
        canvas,
        Offset(-textPainter.width / 2, -textPainter.height / 2),
      );
      canvas.restore();
    }

    // 3. Jarum indikator tetap di tengah atas busur
    final needlePaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx, 6),
      Offset(cx, 21),
      needlePaint,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ZoomArcWheelPainter oldDelegate) {
    return oldDelegate.currentZoom != currentZoom ||
        oldDelegate.minZoom != minZoom ||
        oldDelegate.maxZoom != maxZoom ||
        oldDelegate.majorStops.length != majorStops.length;
  }
}

/// Baris pill zoom horizontal (mis. [0.6] [1×] [2] [5] [10]) yang selalu
/// menyesuaikan kemampuan kamera HP.
/// - Tap chip: langsung lompat ke preset tersebut.
/// - Hold (tekan tahan) & geser kiri/kanan: memunculkan roda zoom melengkung
///   dan langsung memutarnya tanpa perlu melepas jari.
class CameraZoomPresetBar extends StatefulWidget {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final List<double> presets;
  final bool isWheelOpen;
  final ValueChanged<double> onZoomChanged;
  final VoidCallback onWheelOpen;
  final VoidCallback onWheelInteractionEnd;

  const CameraZoomPresetBar({
    super.key,
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.presets,
    required this.isWheelOpen,
    required this.onZoomChanged,
    required this.onWheelOpen,
    required this.onWheelInteractionEnd,
  });

  @override
  State<CameraZoomPresetBar> createState() => _CameraZoomPresetBarState();
}

class _CameraZoomPresetBarState extends State<CameraZoomPresetBar> {
  double _holdStartProgress = 0.0;
  double _holdStartGlobalX = 0.0;

  double _zoomToProgress(double zoom) {
    final safeMin = math.max(0.3, widget.minZoom);
    final safeMax = math.max(safeMin + 0.1, widget.maxZoom);
    final clamped = zoom.clamp(safeMin, safeMax);
    return (math.log(clamped / safeMin) / math.log(safeMax / safeMin))
        .clamp(0.0, 1.0);
  }

  double _progressToZoom(double progress) {
    final safeMin = math.max(0.3, widget.minZoom);
    final safeMax = math.max(safeMin + 0.1, widget.maxZoom);
    final t = progress.clamp(0.0, 1.0);
    return (safeMin * math.pow(safeMax / safeMin, t)).toDouble();
  }

  int _activePresetIndex() {
    if (widget.presets.isEmpty) return 0;
    int bestIdx = 0;
    double bestDiff = double.infinity;
    for (int i = 0; i < widget.presets.length; i++) {
      final diff = (widget.currentZoom - widget.presets[i]).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = _activePresetIndex();

    return GestureDetector(
      key: const ValueKey('camera_zoom_preset_bar'),
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (details) {
        HapticFeedback.mediumImpact();
        _holdStartProgress = _zoomToProgress(widget.currentZoom);
        _holdStartGlobalX = details.globalPosition.dx;
        widget.onWheelOpen();
      },
      onLongPressMoveUpdate: (details) {
        const double pixelsForFullRange = 320.0;
        final dx = details.globalPosition.dx - _holdStartGlobalX;
        // Geser kanan = zoom in, geser kiri = zoom out (atau intuitif mengikuti jari)
        final nextProgress =
            (_holdStartProgress + dx / pixelsForFullRange).clamp(0.0, 1.0);
        widget.onZoomChanged(_progressToZoom(nextProgress));
      },
      onLongPressEnd: (_) {
        widget.onWheelInteractionEnd();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: widget.isWheelOpen
              ? Colors.transparent
              : Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(99),
          border: widget.isWheelOpen
              ? null
              : Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.8,
                ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(widget.presets.length, (index) {
            final preset = widget.presets[index];
            final isActive = index == activeIdx;
            final label = isActive
                ? formatZoomLabel(widget.currentZoom, withX: true)
                : formatZoomLabel(preset);

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onZoomChanged(preset);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 30),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isActive
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: isActive ? 12.5 : 12,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                    color: isActive
                        ? const Color(0xFF38BDF8)
                        : Colors.white.withValues(alpha: 0.88),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
