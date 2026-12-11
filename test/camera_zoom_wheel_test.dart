import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:grid_and_timemark/screens/camera_stamp_screen.dart';
import 'package:grid_and_timemark/widgets/camera_zoom_wheel.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID', null);
  });
  test('buildHardwareZoomPresets adapts to different phone camera capabilities', () {
    // Flagship back camera with ultrawide + 100x
    expect(
      buildHardwareZoomPresets(
        minZoom: 0.6,
        maxZoom: 100.0,
        isFrontCamera: false,
        hasUltrawideBackLens: true,
      ),
      [0.6, 1.0, 2.0, 5.0, 10.0],
    );

    // Mid-range back camera without ultrawide, max 8x
    expect(
      buildHardwareZoomPresets(
        minZoom: 1.0,
        maxZoom: 8.0,
        isFrontCamera: false,
        hasUltrawideBackLens: false,
      ),
      [1.0, 2.0, 5.0],
    );

    // Budget back camera max 4x
    expect(
      buildHardwareZoomPresets(
        minZoom: 1.0,
        maxZoom: 4.0,
        isFrontCamera: false,
        hasUltrawideBackLens: false,
      ),
      [1.0, 2.0, 3.0],
    );

    // Front camera
    expect(
      buildHardwareZoomPresets(
        minZoom: 1.0,
        maxZoom: 4.0,
        isFrontCamera: true,
        hasUltrawideBackLens: true,
      ),
      [1.0, 2.0],
    );
  });

  test('buildArcMajorStops stays within [minZoom, maxZoom] and strictly increases', () {
    final stops = buildArcMajorStops(0.6, 120.0);
    expect(stops.first, closeTo(0.6, 0.01));
    expect(stops.last, lessThanOrEqualTo(120.0));
    for (int i = 1; i < stops.length; i++) {
      expect(stops[i], greaterThan(stops[i - 1]));
    }
  });

  testWidgets('CameraZoomPresetBar opens arc wheel on hold and taps presets', (tester) async {
    double zoom = 1.0;
    bool wheelOpen = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (wheelOpen)
                    CameraZoomArcOverlay(
                      currentZoom: zoom,
                      minZoom: 0.6,
                      maxZoom: 10.0,
                      onZoomChanged: (z) => setState(() => zoom = z),
                      onInteractionStart: () {},
                      onInteractionEnd: () {},
                    ),
                  CameraZoomPresetBar(
                    currentZoom: zoom,
                    minZoom: 0.6,
                    maxZoom: 10.0,
                    presets: const [0.6, 1.0, 2.0, 5.0, 10.0],
                    isWheelOpen: wheelOpen,
                    onZoomChanged: (z) => setState(() => zoom = z),
                    onWheelOpen: () => setState(() => wheelOpen = true),
                    onWheelInteractionEnd: () {},
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('camera_zoom_arc_wheel')), findsNothing);
    expect(find.text('1×'), findsOneWidget);

    // Tap preset 2
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(zoom, 2.0);
    expect(find.text('2×'), findsOneWidget);

    // Hold preset bar to open arc wheel
    await tester.longPress(find.byKey(const ValueKey('camera_zoom_preset_bar')));
    await tester.pumpAndSettle();
    expect(wheelOpen, isTrue);
    expect(find.byKey(const ValueKey('camera_zoom_arc_wheel')), findsOneWidget);

    // Drag left on arc wheel to zoom in
    final prevZoom = zoom;
    await tester.drag(
      find.byKey(const ValueKey('camera_zoom_arc_wheel')),
      const Offset(-80, 0),
    );
    await tester.pumpAndSettle();
    expect(zoom, greaterThan(prevZoom));
  });

  testWidgets('CameraStampScreen shows Foto/Video navbar, ratio selector, Album preview, and simplified templates', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CameraStampScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Foto'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Laporan'), findsNothing);
    expect(find.text('Absensi'), findsNothing);
    expect(find.text('DaftarPeriksa'), findsNothing);
    expect(find.byKey(const ValueKey('camera_zoom_preset_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('camera_album_preview_btn')), findsOneWidget);

    // Ratio selector in top bar
    await tester.tap(find.byKey(const ValueKey('camera_ratio_btn')));
    await tester.pumpAndSettle();
    expect(find.text('4:3'), findsOneWidget);
    expect(find.text('16:9'), findsOneWidget);
    expect(find.text('1:1'), findsOneWidget);
    await tester.tap(find.text('4:3'));
    await tester.pumpAndSettle();

    // Template gallery sheet
    await tester.tap(find.byKey(const ValueKey('camera_template_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Catatan Lapangan'), findsWidgets);
    expect(find.text('Absen Masuk'), findsWidgets);
    expect(find.text('Absen Pulang'), findsWidgets);
    expect(find.text('Watermark Tengah'), findsOneWidget);

    // Tap active template ('Catatan Lapangan') to open Edit tanda air
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tanda air'), findsOneWidget);
    expect(find.text('Simpan'), findsOneWidget);
  });
}
