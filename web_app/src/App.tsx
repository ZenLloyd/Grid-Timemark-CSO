import { useEffect, useState } from 'react';
import {
  Camera,
  LayoutGrid,
  Moon,
  Share,
  Smartphone,
  Sun,
  X,
} from 'lucide-react';
import GridEditor from './components/GridEditor';
import FotoMarkCamera from './components/FotoMarkCamera';

type ActiveScreen = 'home' | 'grid' | 'fotomark';

export default function App() {
  const [screen, setScreen] = useState<ActiveScreen>('home');
  const [isDark, setIsDark] = useState<boolean>(() => {
    const saved = localStorage.getItem('gtm_theme');
    return saved ? saved === 'dark' : true;
  });
  const [showInstallGuide, setShowInstallGuide] = useState(false);

  useEffect(() => {
    const root = document.documentElement;
    if (isDark) {
      root.classList.add('dark');
    } else {
      root.classList.remove('dark');
    }
    localStorage.setItem('gtm_theme', isDark ? 'dark' : 'light');
  }, [isDark]);

  if (screen === 'grid') {
    return (
      <GridEditor
        isDark={isDark}
        onToggleTheme={() => setIsDark((d) => !d)}
        onBack={() => setScreen('home')}
      />
    );
  }

  if (screen === 'fotomark') {
    return (
      <FotoMarkCamera
        isDark={isDark}
        onToggleTheme={() => setIsDark((d) => !d)}
        onBack={() => setScreen('home')}
      />
    );
  }

  return (
    <div className="min-h-[100dvh] flex flex-col bg-slate-50 dark:bg-[#0B1117] text-slate-900 dark:text-slate-100 transition-colors">
      <div className="w-full max-w-md mx-auto flex-1 flex flex-col px-5 pt-4 pb-6">
        {/* Top Bar */}
        <header className="flex items-center gap-3">
          <img
            src="/app-icon.png"
            alt="Grid & TimeMark"
            className="w-10 h-10 rounded-xl shadow-md object-cover"
          />
          <h1 className="text-xl font-black tracking-tight">Grid &amp; TimeMark</h1>
          <div className="ml-auto flex items-center gap-1.5">
            <button
              onClick={() => setShowInstallGuide(true)}
              title="Pasang di Layar Utama iPhone/Android"
              className="w-9 h-9 rounded-full flex items-center justify-center bg-slate-200/80 dark:bg-slate-800/90 hover:bg-slate-300 dark:hover:bg-slate-700 transition"
            >
              <Smartphone className="w-4 h-4 text-teal-500" />
            </button>
            <button
              onClick={() => setIsDark((d) => !d)}
              title="Ganti Tema"
              className="w-9 h-9 rounded-full flex items-center justify-center bg-slate-200/80 dark:bg-slate-800/90 hover:bg-slate-300 dark:hover:bg-slate-700 transition"
            >
              {isDark ? (
                <Sun className="w-4 h-4 text-amber-400" />
              ) : (
                <Moon className="w-4 h-4 text-slate-700" />
              )}
            </button>
          </div>
        </header>

        <div className="flex-1 flex flex-col justify-center gap-5 my-4">
          {/* Team Identity */}
          <p className="text-center text-sm font-extrabold tracking-wide text-slate-600 dark:text-slate-300">
            CSO - Gardener - TIM
          </p>

          {/* Hero Preview Card */}
          <div className="rounded-3xl p-6 bg-gradient-to-br from-emerald-800/95 via-teal-800/90 to-slate-900 text-white shadow-xl border border-teal-500/20">
            <div className="mx-auto w-56 rounded-2xl bg-white p-2 shadow-lg grid grid-cols-2 gap-1.5 mb-5">
              <div className="grid grid-rows-2 gap-1.5">
                <div className="grid grid-cols-2 gap-1.5">
                  <div className="h-11 rounded-lg bg-emerald-500 flex items-center justify-center text-[10px] font-bold">
                    1-50
                  </div>
                  <div className="h-11 rounded-lg bg-teal-600 flex items-center justify-center text-[10px] font-bold">
                    HD
                  </div>
                </div>
                <div className="h-12 rounded-lg bg-emerald-700 flex items-center justify-center text-[10px] font-black tracking-wide">
                  MAX 50 FOTO
                </div>
              </div>
              <div className="rounded-lg bg-sky-600 p-2 flex flex-col justify-end">
                <span className="text-[9px] font-black leading-tight">
                  FOTO MARK
                </span>
                <span className="text-[8px] text-sky-100 leading-tight">
                  GPS &amp; Waktu
                </span>
              </div>
            </div>
            <h2 className="text-center text-base font-extrabold">
              Kolase Laporan &amp; Kamera Timestamp
            </h2>
            <p className="text-center text-xs text-teal-100/80 mt-1">
              Pilih fitur di bawah untuk mulai bekerja (Web PWA · iOS &amp; Android)
            </p>
          </div>

          {/* 2 Main Feature Cards */}
          <div className="grid grid-cols-2 gap-3.5">
            <button
              onClick={() => setScreen('grid')}
              className="group text-left min-h-[144px] rounded-3xl p-4 bg-gradient-to-br from-emerald-500 to-teal-700 text-white shadow-lg shadow-emerald-600/25 active:scale-[0.98] transition flex flex-col justify-between"
            >
              <div className="flex justify-end">
                <div className="w-11 h-11 rounded-2xl bg-white/20 flex items-center justify-center">
                  <LayoutGrid className="w-6 h-6 text-white" />
                </div>
              </div>
              <div>
                <div className="text-lg font-black leading-tight">Grid</div>
                <div className="text-xs text-emerald-50/90 font-medium mt-0.5">
                  Kolase 1–50 Foto
                </div>
              </div>
            </button>

            <button
              onClick={() => setScreen('fotomark')}
              className="group text-left min-h-[144px] rounded-3xl p-4 bg-gradient-to-br from-teal-500 to-sky-700 text-white shadow-lg shadow-sky-600/25 active:scale-[0.98] transition flex flex-col justify-between"
            >
              <div className="flex justify-end">
                <div className="w-11 h-11 rounded-2xl bg-white/20 flex items-center justify-center">
                  <Camera className="w-6 h-6 text-white" />
                </div>
              </div>
              <div>
                <div className="text-lg font-black leading-tight">Foto Mark</div>
                <div className="text-xs text-sky-50/90 font-medium mt-0.5">
                  Kamera Timestamp
                </div>
              </div>
            </button>
          </div>
        </div>

        {/* Footer: ZenLloyd above Created by Latif Muhith Wibowo */}
        <footer className="text-center opacity-50 pt-2">
          <div className="text-[11px] font-medium tracking-widest">ZenLloyd</div>
          <div className="text-[10px] tracking-wide">
            Created by Latif Muhith Wibowo
          </div>
        </footer>
      </div>

      {/* Modal Panduan Install di iPhone / Android */}
      {showInstallGuide && (
        <div
          className="fixed inset-0 z-50 bg-black/70 flex items-end sm:items-center justify-center p-4"
          onClick={() => setShowInstallGuide(false)}
        >
          <div
            className="w-full max-w-sm rounded-3xl bg-white dark:bg-slate-900 p-5 shadow-2xl border border-slate-200 dark:border-slate-800"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between mb-3">
              <h3 className="text-base font-extrabold">
                Pasang di Layar Utama (iPhone &amp; Android)
              </h3>
              <button
                onClick={() => setShowInstallGuide(false)}
                className="p-1 rounded-full hover:bg-slate-100 dark:hover:bg-slate-800"
              >
                <X className="w-5 h-5" />
              </button>
            </div>
            <div className="space-y-3 text-xs text-slate-600 dark:text-slate-300 leading-relaxed">
              <div className="p-3 rounded-2xl bg-slate-100 dark:bg-slate-800/80">
                <p className="font-bold text-slate-900 dark:text-white mb-1 flex items-center gap-1.5">
                  <Share className="w-3.5 h-3.5 text-teal-500" /> Pengguna iPhone (Safari):
                </p>
                <ol className="list-decimal list-inside space-y-1">
                  <li>Buka link web ini di <b>Safari</b>.</li>
                  <li>Ketuk tombol <b>Share</b> (kotak panah ke atas di bawah).</li>
                  <li>Pilih <b>Add to Home Screen / Tambah ke Layar Utama</b>.</li>
                  <li>Ketuk <b>Add</b> — langsung tampil fullscreen seperti aplikasi!</li>
                </ol>
              </div>
              <div className="p-3 rounded-2xl bg-slate-100 dark:bg-slate-800/80">
                <p className="font-bold text-slate-900 dark:text-white mb-1">
                  Pengguna Android (Chrome):
                </p>
                <p>
                  Ketuk menu <b>⋮</b> di kanan atas Chrome → pilih{' '}
                  <b>Tambahkan ke layar utama / Install app</b>.
                </p>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
