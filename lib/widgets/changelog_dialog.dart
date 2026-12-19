import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

class ChangelogDialog extends StatefulWidget {
  final String versionKey;
  final int autoCloseSeconds;

  const ChangelogDialog({
    super.key,
    required this.versionKey,
    this.autoCloseSeconds = 10,
  });

  @override
  State<ChangelogDialog> createState() => _ChangelogDialogState();
}

class _ChangelogDialogState extends State<ChangelogDialog> {
  late int _remainingSeconds;
  Timer? _countdownTimer;
  bool _timerPaused = false;
  bool _dontShowAgain = false;
  bool _showHistory = false;

  static const _ChangelogRelease _latestRelease = _ChangelogRelease(
    version: '1.2.3',
    date: '19 Des 2026',
    items: [
      _ChangelogItem(
        title: 'Auto-Rotate Landscape (Foto & Watermark Ikut Miring)',
        description:
            'Saat HP dimiringkan 90°, jam, tanggal, lokasi, peta mini, dan hasil foto/video otomatis berputar tegak lurus landscape walau kunci rotasi HP mati.',
      ),
      _ChangelogItem(
        title: 'Deteksi Lensa Ultrawide (0.5x / 0.6x) Multi-HP',
        description:
            'Dukungan jalur Camera2 native untuk lensa ultrawide terpisah/fisik di berbagai merek HP, plus ringkasan Info Lensa HP di menu pengaturan.',
      ),
      _ChangelogItem(
        title: 'Perapian Tampilan Watermark Tengah',
        description:
            'Ikon pin lokasi di Watermark Tengah dihapus agar teks alamat rata tengah lebih bersih dan presisi.',
      ),
    ],
  );

  static const List<_ChangelogRelease> _historyReleases = [
    _ChangelogRelease(
      version: '1.2.2',
      date: '17 Des 2026',
      items: [
        _ChangelogItem(
          title: 'Pengatur Kecerahan & Tap-to-Focus Kamera',
          description:
              'Ketuk layar viewfinder untuk mengunci fokus, lalu geser naik/turun 1 jari untuk mengatur kecerahan (EV) secara mulus seperti kamera bawaan.',
        ),
        _ChangelogItem(
          title: 'Fix Sudut Pandang Kamera 1x (Sensor Penuh 4:3)',
          description:
              'Mode Foto kini memakai sensor penuh 4:3 tanpa crop 16:9, sehingga lebar 1x sama dengan kamera bawaan HP dan tetap instan tanpa delay.',
        ),
        _ChangelogItem(
          title: 'Unduh Update di Latar Belakang & Notif Cek Update',
          description:
              'Pembaruan kini bisa diunduh di latar belakang lewat bar notifikasi Android, ditambah badge notif di tombol Cek Update jika ditunda.',
        ),
      ],
    ),
    _ChangelogRelease(
      version: '1.2.1',
      date: '12 Des 2026',
      items: [
        _ChangelogItem(
          title: 'Jepret Foto Mark Instan (Tanpa Delay)',
          description:
              'Jepretan kamera kini instan tanpa jeda (zero-lag) dengan simpan ke galeri di latar belakang, tanpa membekukan kamera.',
        ),
        _ChangelogItem(
          title: 'Fix Auto-Update Muter Terus',
          description:
              'Unduhan pembaruan langsung lewat CDN cepat dengan timeout anti-macet, verifikasi keutuhan file, dan tombol cadangan lewat Browser.',
        ),
        _ChangelogItem(
          title: 'Riwayat Pembaruan per Versi',
          description:
              'Tampilan "Apa yang Baru?" kini ringkas hanya menampilkan versi terbaru, lengkap dengan menu Riwayat Versi Sebelumnya.',
        ),
      ],
    ),
    _ChangelogRelease(
      version: '1.2.0',
      date: '11 Des 2026',
      items: [
        _ChangelogItem(
          title: 'Kamera Foto Mark & Video TimeMark Resmi Hadir',
          description:
              'Mode Foto dan Video lengkap dengan stempel waktu, alamat GPS, koordinat, peta mini, pilihan rasio (4:3, 16:9, 1:1, Full), dan 8 templat.',
        ),
        _ChangelogItem(
          title: 'Rekam Video + Watermark Otomatis & Kode Video',
          description:
              'Hasil rekaman video langsung ditempel tanda air TimeMark dengan label Kode Video otomatis dan tersimpan ke Galeri.',
        ),
        _ChangelogItem(
          title: 'Roda Zoom Melengkung Adaptif & Foto Lokal',
          description:
              'Tahan tombol zoom untuk roda zoom mulus sesuai lensa HP, plus Foto Lokal untuk melihat foto & memutar video langsung di aplikasi.',
        ),
        _ChangelogItem(
          title: 'Dark Mode Penuh & Shortcut Volume Bawah',
          description:
              'Foto Mark mendukung mode gelap, kode verifikasi aktif otomatis, dan tombol Volume Bawah bisa dipakai untuk capture.',
        ),
        _ChangelogItem(
          title: 'Upgrade Editor Grid: Tap 0ms, Garis Bantu & Zoom Bebas',
          description:
              'Klik foto langsung responsif tanpa delay, garis bantu sejajar (Sisi & Tengah) yang bisa dimati-nyalakan, serta pinch-zoom dari luar kotak sel.',
        ),
      ],
    ),
    _ChangelogRelease(
      version: '1.1.6',
      date: '23 Nov 2026',
      items: [
        _ChangelogItem(
          title: 'Sistem Auto-Update In-App (Gaya OBS Studio)',
          description:
              'Otomatis mendeteksi pembaruan saat aplikasi dibuka lengkap dengan rincian fitur baru, pilihan Update Sekarang atau Nanti Saja.',
        ),
        _ChangelogItem(
          title: 'Identitas CSO - Gardener - TIM',
          description:
              'Pembaruan tampilan beranda untuk tim CSO, Gardener, dan TIM.',
        ),
      ],
    ),
    _ChangelogRelease(
      version: '1.1.5',
      date: '14 Nov 2026',
      items: [
        _ChangelogItem(
          title: 'Pentil Tarik Ukuran Teks (Resize Handle)',
          description:
              'Tarik pentil biru di sudut kotak teks, cubit 2 jari, atau gunakan slider di tab Ketik untuk ubah ukuran tulisan.',
        ),
        _ChangelogItem(
          title: 'Katalog Grid 1–50 Foto & Anti Foto Blank',
          description:
              'Tata letak simetris hingga 50 foto dengan cache lokal otomatis dan ekspor galeri HD.',
        ),
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _remainingSeconds = widget.autoCloseSeconds;
    _startTimer();
  }

  void _startTimer() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _timerPaused) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        _dismissDialog();
      } else {
        setState(() {
          _remainingSeconds--;
        });
      }
    });
  }

  void _pauseAutoClose() {
    if (!_timerPaused) {
      _countdownTimer?.cancel();
      _timerPaused = true;
    }
  }

  Future<void> _savePreferenceIfChecked() async {
    if (_dontShowAgain) {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file =
            File('${dir.path}/hide_changelog_${widget.versionKey}.txt');
        await file.writeAsString('hidden');
      } catch (_) {}
    }
  }

  void _dismissDialog() async {
    _countdownTimer?.cancel();
    await _savePreferenceIfChecked();
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  void _dismissAndNeverShowAgain() async {
    _countdownTimer?.cancel();
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/hide_changelog_${widget.versionKey}.txt');
      await file.writeAsString('hidden');
    } catch (_) {}
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Widget _buildBulletItem(ColorScheme scheme, _ChangelogItem item,
      {bool muted = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 7),
          width: muted ? 5.5 : 6.5,
          height: muted ? 5.5 : 6.5,
          decoration: BoxDecoration(
            color: muted ? scheme.onSurfaceVariant : scheme.primary,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: TextStyle(
                  fontSize: muted ? 12.5 : 13.5,
                  fontWeight: FontWeight.w800,
                  color: muted ? scheme.onSurface.withValues(alpha: 0.85) : null,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.description,
                style: TextStyle(
                  fontSize: muted ? 11.5 : 12,
                  color: scheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.history_rounded,
                      color: scheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Apa yang Baru?',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          'Versi ${_latestRelease.version} · ${_latestRelease.date}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Tutup',
                    onPressed: _dismissDialog,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),

              // Daftar Pembaruan Versi Terbaru + Riwayat Versi Sebelumnya
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < _latestRelease.items.length; i++) ...[
                        _buildBulletItem(scheme, _latestRelease.items[i]),
                        if (i < _latestRelease.items.length - 1)
                          const SizedBox(height: 12),
                      ],

                      const SizedBox(height: 16),

                      // Tombol Toggle Riwayat Versi Sebelumnya
                      InkWell(
                        onTap: () {
                          _pauseAutoClose();
                          setState(() => _showHistory = !_showHistory);
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.history_toggle_off_rounded,
                                size: 17,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Riwayat Versi Sebelumnya (${_historyReleases.length})',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                              Icon(
                                _showHistory
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),

                      if (_showHistory) ...[
                        const SizedBox(height: 12),
                        for (final rel in _historyReleases) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: scheme.outlineVariant
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.primary
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'v${rel.version}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      rel.date,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                for (int j = 0; j < rel.items.length; j++) ...[
                                  _buildBulletItem(
                                    scheme,
                                    rel.items[j],
                                    muted: true,
                                  ),
                                  if (j < rel.items.length - 1)
                                    const SizedBox(height: 8),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),

              const Divider(height: 1),
              const SizedBox(height: 8),

              // Checkbox Jangan Tampilkan Lagi
              InkWell(
                onTap: () {
                  setState(() {
                    _dontShowAgain = !_dontShowAgain;
                  });
                },
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: _dontShowAgain,
                          onChanged: (val) {
                            setState(() {
                              _dontShowAgain = val ?? false;
                            });
                          },
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Jangan tampilkan lagi',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // Tombol Aksi Bawah: Lewati & Tutup (Countdown)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _dismissAndNeverShowAgain,
                    child: Text(
                      'Jangan Tampilkan Lagi',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _dismissDialog,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      _timerPaused ? 'Tutup' : 'Tutup (${_remainingSeconds}s)',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChangelogRelease {
  final String version;
  final String date;
  final List<_ChangelogItem> items;

  const _ChangelogRelease({
    required this.version,
    required this.date,
    required this.items,
  });
}

class _ChangelogItem {
  final String title;
  final String description;

  const _ChangelogItem({
    required this.title,
    required this.description,
  });
}
