import { useCallback, useEffect, useRef, useState } from 'react';
import {
  ArrowLeft,
  CheckCircle2,
  Download,
  Edit3,
  Grid3X3,
  Image as ImageIcon,
  LayoutGrid,
  MapPin,
  Moon,
  RefreshCcw,
  Sun,
  Trash2,
  X,
} from 'lucide-react';

interface FotoMarkCameraProps {
  isDark: boolean;
  onToggleTheme: () => void;
  onBack: () => void;
}

interface TemplateSpec {
  id: string;
  name: string;
  defaultTitle: string;
  accent: string;
  cardStyle?: boolean;
}

const TEMPLATES: TemplateSpec[] = [
  { id: 'catatan_lapangan', name: 'Catatan Lapangan', defaultTitle: '', accent: '#14B8A6' },
  { id: 'absen_masuk', name: 'Absen Masuk', defaultTitle: 'Absen Masuk', accent: '#10B981' },
  { id: 'absen_pulang', name: 'Absen Pulang', defaultTitle: 'Absen Pulang', accent: '#0EA5E9' },
  { id: 'watermark_tengah', name: 'Watermark Tengah', defaultTitle: '', accent: '#14B8A6' },
  { id: 'lanskap', name: 'Lanskap & Kebersihan', defaultTitle: 'Lanskap & Kebersihan', accent: '#10B981', cardStyle: true },
  { id: 'patroli', name: 'Patroli Keamanan', defaultTitle: 'Patroli Keamanan', accent: '#2563EB', cardStyle: true },
  { id: 'inspeksi', name: 'Inspeksi Properti', defaultTitle: 'Inspeksi Properti', accent: '#F59E0B', cardStyle: true },
  { id: 'serah_terima', name: 'Serah Terima', defaultTitle: 'Serah Terima', accent: '#8B5CF6', cardStyle: true },
];

type AspectId = '4:3' | '16:9' | '1:1' | 'full';
const ASPECTS: { id: AspectId; label: string; ratio: number | null }[] = [
  { id: '4:3', label: '4:3', ratio: 3 / 4 },
  { id: '16:9', label: '16:9', ratio: 9 / 16 },
  { id: '1:1', label: '1:1', ratio: 1 },
  { id: 'full', label: 'Full', ratio: null },
];

const FONT_COLORS = ['#FFFFFF', '#0F172A', '#FACC15', '#38BDF8', '#34D399', '#F87171'];

function generatePhotoCode(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let out = '';
  for (let i = 0; i < 14; i++) {
    out += chars[Math.floor(Math.random() * chars.length)];
  }
  return out;
}

function formatIndoTime(d: Date) {
  const hh = String(d.getHours()).padStart(2, '0');
  const mm = String(d.getMinutes()).padStart(2, '0');
  return `${hh}:${mm}`;
}

function formatIndoDate(d: Date) {
  const days = ['Min', 'Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
  return `${days[d.getDay()]}, ${String(d.getDate()).padStart(2, '0')} ${months[d.getMonth()]} ${d.getFullYear()}`;
}

export default function FotoMarkCamera({
  isDark,
  onToggleTheme,
  onBack,
}: FotoMarkCameraProps) {
  const videoRef = useRef<HTMLVideoElement>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const galleryInputRef = useRef<HTMLInputElement>(null);
  const pinchRef = useRef<{
    pointers: Map<number, { x: number; y: number }>;
    startDist: number;
    startZoom: number;
  }>({ pointers: new Map(), startDist: 0, startZoom: 1 });

  const [facingMode, setFacingMode] = useState<'environment' | 'user'>('environment');
  const [cameraError, setCameraError] = useState<string | null>(null);
  const [aspectId, setAspectId] = useState<AspectId>('4:3');
  const [showGrid, setShowGrid] = useState(false);
  const [zoom, setZoom] = useState(1);
  const [flashFx, setFlashFx] = useState(false);

  const [now, setNow] = useState(new Date());
  const [coords, setCoords] = useState('Menunggu sinyal GPS...');
  const [address, setAddress] = useState('Mencari lokasi GPS...');
  const [altitude, setAltitude] = useState('');
  const [photoCode, setPhotoCode] = useState(generatePhotoCode);

  // Settings persisted in localStorage
  const loadBool = (k: string, def: boolean) => {
    const v = localStorage.getItem(k);
    return v === null ? def : v === 'true';
  };
  const [templateId, setTemplateId] = useState(
    () => localStorage.getItem('gtm_tm_tpl') || 'catatan_lapangan'
  );
  const [subject, setSubject] = useState(() => localStorage.getItem('gtm_tm_sub') || '');
  const [officer, setOfficer] = useState(() => localStorage.getItem('gtm_tm_off') || '');
  const [company, setCompany] = useState(() => localStorage.getItem('gtm_tm_comp') || '');
  const [note, setNote] = useState(() => localStorage.getItem('gtm_tm_note') || '');
  const [tag, setTag] = useState(() => localStorage.getItem('gtm_tm_tag') || '');
  const [showTime, setShowTime] = useState(() => loadBool('gtm_tm_time', true));
  const [showDate, setShowDate] = useState(() => loadBool('gtm_tm_date', true));
  const [showAddr, setShowAddr] = useState(() => loadBool('gtm_tm_addr', true));
  const [showCoords, setShowCoords] = useState(() => loadBool('gtm_tm_coords', true));
  const [showAlt, setShowAlt] = useState(() => loadBool('gtm_tm_alt', false));
  const [showCode, setShowCode] = useState(() => loadBool('gtm_tm_code', true));
  const [fontColor, setFontColor] = useState(
    () => localStorage.getItem('gtm_tm_fc') || '#FFFFFF'
  );
  const [opacity, setOpacity] = useState(1);

  const [showEditSheet, setShowEditSheet] = useState(false);
  const [showTemplateSheet, setShowTemplateSheet] = useState(false);
  const [showLocalViewer, setShowLocalViewer] = useState(false);
  const [capturedPhotos, setCapturedPhotos] = useState<string[]>([]);
  const [viewerIdx, setViewerIdx] = useState(0);
  const [pickedBgUrl, setPickedBgUrl] = useState<string | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast(null), 1800);
  };

  useEffect(() => {
    localStorage.setItem('gtm_tm_tpl', templateId);
    localStorage.setItem('gtm_tm_sub', subject);
    localStorage.setItem('gtm_tm_off', officer);
    localStorage.setItem('gtm_tm_comp', company);
    localStorage.setItem('gtm_tm_note', note);
    localStorage.setItem('gtm_tm_tag', tag);
    localStorage.setItem('gtm_tm_time', String(showTime));
    localStorage.setItem('gtm_tm_date', String(showDate));
    localStorage.setItem('gtm_tm_addr', String(showAddr));
    localStorage.setItem('gtm_tm_coords', String(showCoords));
    localStorage.setItem('gtm_tm_alt', String(showAlt));
    localStorage.setItem('gtm_tm_code', String(showCode));
    localStorage.setItem('gtm_tm_fc', fontColor);
  }, [templateId, subject, officer, company, note, tag, showTime, showDate, showAddr, showCoords, showAlt, showCode, fontColor]);

  // Live clock
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 1000);
    return () => window.clearInterval(id);
  }, []);

  // Camera initialization
  const startCamera = useCallback(async (mode: 'environment' | 'user') => {
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
    }
    setCameraError(null);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: {
          facingMode: { ideal: mode },
          width: { ideal: 1920 },
          height: { ideal: 1440 },
        },
        audio: false,
      });
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play().catch(() => {});
      }
    } catch {
      setCameraError('Izin kamera belum diberikan atau tidak tersedia di browser ini.');
    }
  }, []);

  useEffect(() => {
    startCamera(facingMode);
    return () => {
      streamRef.current?.getTracks().forEach((t) => t.stop());
    };
  }, [facingMode, startCamera]);

  // Live GPS + Reverse Geocode (OpenStreetMap Nominatim)
  const refreshGps = useCallback(() => {
    if (!navigator.geolocation) {
      setAddress('GPS tidak didukung browser ini');
      return;
    }
    setAddress('Mencari lokasi GPS...');
    navigator.geolocation.getCurrentPosition(
      async (pos) => {
        const { latitude, longitude, accuracy, altitude: alt } = pos.coords;
        setCoords(
          `${latitude.toFixed(6)}, ${longitude.toFixed(6)} (±${Math.round(accuracy)}m)`
        );
        if (alt !== null && !Number.isNaN(alt)) {
          setAltitude(`${Math.round(alt)} m`);
        }
        try {
          const res = await fetch(
            `https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${latitude}&lon=${longitude}&accept-language=id`
          );
          const data = await res.json();
          if (data?.display_name) {
            setAddress(data.display_name);
          } else {
            setAddress('Alamat tidak ditemukan (koordinat valid)');
          }
        } catch {
          setAddress('Alamat tidak tersedia offline (koordinat valid)');
        }
      },
      (err) => {
        setAddress(
          err.code === 1
            ? 'Izin lokasi ditolak. Aktifkan lokasi di browser.'
            : 'Gagal mendapatkan sinyal GPS.'
        );
      },
      { enableHighAccuracy: true, timeout: 15000 }
    );
  }, []);

  useEffect(() => {
    refreshGps();
  }, [refreshGps]);

  const activeTpl = TEMPLATES.find((t) => t.id === templateId) || null;
  const effectiveTitle = subject.trim() || activeTpl?.defaultTitle || '';
  const activeAspect = ASPECTS.find((a) => a.id === aspectId) || ASPECTS[0];

  const capturePhoto = async () => {
    const video = videoRef.current;
    if (!pickedBgUrl && (!video || video.videoWidth === 0)) {
      showToast('Kamera belum siap');
      return;
    }

    setFlashFx(true);
    window.setTimeout(() => setFlashFx(false), 110);

    let srcW = 1440;
    let srcH = 1920;
    let imgEl: HTMLImageElement | null = null;

    if (pickedBgUrl) {
      imgEl = new Image();
      imgEl.src = pickedBgUrl;
      await new Promise((r) => {
        imgEl!.onload = r;
        imgEl!.onerror = r;
      });
      srcW = imgEl.naturalWidth || 1440;
      srcH = imgEl.naturalHeight || 1920;
    } else if (video) {
      srcW = video.videoWidth;
      srcH = video.videoHeight;
    }

    const targetRatio = activeAspect.ratio ?? 9 / 16;
    const outW = targetRatio >= 1 ? 1920 : Math.round(1920 * targetRatio);
    const outH = targetRatio >= 1 ? Math.round(1920 / targetRatio) : 1920;

    const canvas = document.createElement('canvas');
    canvas.width = outW;
    canvas.height = outH;
    const ctx = canvas.getContext('2d')!;

    // Crop source cleanly with digital zoom (anti-gepeng)
    const srcRatio = srcW / srcH;
    let cropW = srcW;
    let cropH = srcH;
    if (srcRatio > targetRatio) {
      cropW = srcH * targetRatio;
    } else {
      cropH = srcW / targetRatio;
    }
    cropW /= zoom;
    cropH /= zoom;
    const sx = (srcW - cropW) / 2;
    const sy = (srcH - cropH) / 2;

    ctx.save();
    if (!pickedBgUrl && facingMode === 'user') {
      ctx.translate(outW, 0);
      ctx.scale(-1, 1);
    }
    if (imgEl) {
      ctx.drawImage(imgEl, sx, sy, cropW, cropH, 0, 0, outW, outH);
    } else if (video) {
      ctx.drawImage(video, sx, sy, cropW, cropH, 0, 0, outW, outH);
    }
    ctx.restore();

    // Draw watermark on canvas
    if (templateId !== 'none') {
      const grad = ctx.createLinearGradient(0, outH - 460, 0, outH);
      grad.addColorStop(0, 'rgba(0,0,0,0)');
      grad.addColorStop(1, 'rgba(0,0,0,0.68)');
      ctx.fillStyle = grad;
      ctx.fillRect(0, outH - 460, outW, 460);

      ctx.save();
      ctx.globalAlpha = opacity;
      const lines: string[] = [];
      if (showTime) lines.push(`Waktu: ${formatIndoTime(now)}`);
      if (showDate) lines.push(`Tanggal: ${formatIndoDate(now)}`);
      if (showAddr) lines.push(`Lokasi: ${address}`);
      if (showCoords) lines.push(`Koordinat: ${coords}`);
      if (showAlt && altitude) lines.push(`Ketinggian: ${altitude}`);
      if (officer.trim()) lines.push(`Petugas: ${officer.trim()}`);
      if (company.trim()) lines.push(`Tim/Perusahaan: ${company.trim()}`);
      if (note.trim()) lines.push(`Catatan: ${note.trim()}`);
      if (tag.trim()) lines.push(tag.trim());
      if (showCode) lines.push(`Kode Foto: ${photoCode}`);

      const padX = 48;
      const maxTextW = outW - padX * 2;
      const fontSize = Math.round(outW * 0.025);
      ctx.font = `700 ${fontSize}px system-ui, -apple-system, sans-serif`;

      // Word wrap lines
      const wrapped: string[] = [];
      for (const line of lines) {
        const words = line.split(' ');
        let cur = '';
        for (const w of words) {
          const test = cur ? `${cur} ${w}` : w;
          if (ctx.measureText(test).width > maxTextW && cur) {
            wrapped.push(cur);
            cur = w;
          } else {
            cur = test;
          }
        }
        if (cur) wrapped.push(cur);
      }

      const lineH = Math.round(fontSize * 1.38);
      let cursorY = outH - 48;

      ctx.shadowColor = 'rgba(0,0,0,0.75)';
      ctx.shadowBlur = 8;
      ctx.fillStyle = fontColor;
      ctx.textAlign = templateId === 'watermark_tengah' ? 'center' : 'left';
      const drawX = templateId === 'watermark_tengah' ? outW / 2 : padX;

      for (let i = wrapped.length - 1; i >= 0; i--) {
        ctx.fillText(wrapped[i], drawX, cursorY);
        cursorY -= lineH;
      }

      if (effectiveTitle || templateId === 'watermark_tengah') {
        const titleStr =
          templateId === 'watermark_tengah'
            ? formatIndoTime(now)
            : effectiveTitle;
        const titleSize = Math.round(
          outW * (templateId === 'watermark_tengah' ? 0.095 : 0.044)
        );
        ctx.font = `900 ${titleSize}px system-ui, -apple-system, sans-serif`;
        ctx.fillText(titleStr, drawX, cursorY - 12);
      }
      ctx.restore();
    }

    const blob = await new Promise<Blob | null>((res) =>
      canvas.toBlob(res, 'image/jpeg', 0.93)
    );
    if (!blob) return;

    const url = URL.createObjectURL(blob);
    setCapturedPhotos((prev) => [url, ...prev]);
    setPickedBgUrl(null);
    setPhotoCode(generatePhotoCode());

    const fileName = `FotoMark_${Date.now()}.jpg`;
    const file = new File([blob], fileName, { type: 'image/jpeg' });
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      try {
        await navigator.share({ files: [file], title: 'Foto Mark' });
        showToast('Siap disimpan ke Galeri!');
        return;
      } catch {
        // Fallback to download
      }
    }
    const a = document.createElement('a');
    a.href = url;
    a.download = fileName;
    a.click();
    showToast('Foto Timestamp tersimpan!');
  };

  return (
    <div className="h-[100dvh] flex flex-col bg-white dark:bg-slate-950 text-slate-900 dark:text-slate-100 select-none overflow-hidden">
      <input
        ref={galleryInputRef}
        type="file"
        accept="image/*"
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          if (f) setPickedBgUrl(URL.createObjectURL(f));
          e.target.value = '';
        }}
      />

      {/* Top Bar */}
      <header className="flex items-center justify-between px-3 py-2 border-b border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 shrink-0">
        <div className="flex items-center gap-1">
          <button
            onClick={onBack}
            className="p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800"
          >
            <ArrowLeft className="w-5 h-5" />
          </button>
          <button
            onClick={() => setShowGrid((g) => !g)}
            className={`p-2 rounded-xl ${
              showGrid ? 'text-teal-500 bg-teal-500/10' : ''
            }`}
            title="Grid 3×3"
          >
            <Grid3X3 className="w-4 h-4" />
          </button>
          <button onClick={onToggleTheme} className="p-2 rounded-xl">
            {isDark ? <Sun className="w-4 h-4 text-amber-400" /> : <Moon className="w-4 h-4" />}
          </button>
        </div>

        {/* Aspect Ratio Selector */}
        <div className="flex items-center gap-1 bg-slate-100 dark:bg-slate-800 p-0.5 rounded-xl">
          {ASPECTS.map((a) => (
            <button
              key={a.id}
              onClick={() => setAspectId(a.id)}
              className={`px-2 py-1 rounded-lg text-[11px] font-extrabold transition ${
                aspectId === a.id
                  ? 'bg-teal-500 text-white'
                  : 'text-slate-600 dark:text-slate-300'
              }`}
            >
              {a.label}
            </button>
          ))}
        </div>

        <div className="flex items-center gap-1">
          <button
            onClick={refreshGps}
            className="px-2 py-1 rounded-full bg-emerald-500/15 text-emerald-500 text-[11px] font-extrabold flex items-center gap-1"
            title="Perbarui GPS"
          >
            <MapPin className="w-3.5 h-3.5" /> GPS
          </button>
          <button
            onClick={() =>
              setFacingMode((m) => (m === 'environment' ? 'user' : 'environment'))
            }
            className="p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800"
            title="Balik Kamera"
          >
            <RefreshCcw className="w-4 h-4" />
          </button>
        </div>
      </header>

      {/* Viewfinder (supports 2-finger pinch-to-zoom!) */}
      <div
        className="flex-1 bg-black relative flex items-center justify-center overflow-hidden touch-none"
        onPointerDown={(e) => {
          const p = pinchRef.current;
          p.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
          if (p.pointers.size === 2) {
            const pts = Array.from(p.pointers.values());
            p.startDist = Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y);
            p.startZoom = zoom;
          }
        }}
        onPointerMove={(e) => {
          const p = pinchRef.current;
          if (!p.pointers.has(e.pointerId)) return;
          p.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
          if (p.pointers.size === 2 && p.startDist > 10) {
            const pts = Array.from(p.pointers.values());
            const dist = Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y);
            const next = Math.min(5, Math.max(1, p.startZoom * (dist / p.startDist)));
            setZoom(+next.toFixed(2));
          }
        }}
        onPointerUp={(e) => {
          pinchRef.current.pointers.delete(e.pointerId);
        }}
        onPointerCancel={(e) => {
          pinchRef.current.pointers.delete(e.pointerId);
        }}
      >
        <div
          style={
            activeAspect.ratio
              ? { aspectRatio: `${activeAspect.ratio}`, maxHeight: '100%', maxWidth: '100%' }
              : undefined
          }
          className={`relative overflow-hidden bg-slate-900 ${
            activeAspect.ratio ? 'h-full' : 'w-full h-full'
          }`}
        >
          {pickedBgUrl ? (
            <img
              src={pickedBgUrl}
              alt=""
              className="w-full h-full object-cover"
            />
          ) : cameraError ? (
            <div className="w-full h-full flex flex-col items-center justify-center p-6 text-center text-slate-300 gap-3">
              <p className="text-xs">{cameraError}</p>
              <button
                onClick={() => galleryInputRef.current?.click()}
                className="px-4 py-2 rounded-xl bg-teal-500 text-white text-xs font-bold"
              >
                Pilih Foto dari Galeri
              </button>
            </div>
          ) : (
            <video
              ref={videoRef}
              autoPlay
              playsInline
              muted
              style={{
                transform: `${facingMode === 'user' ? 'scaleX(-1) ' : ''}scale(${zoom})`,
              }}
              className="w-full h-full object-cover transition-transform duration-75"
            />
          )}

          {/* Grid 3x3 */}
          {showGrid && (
            <div className="pointer-events-none absolute inset-0 grid grid-cols-3 grid-rows-3">
              {Array.from({ length: 9 }).map((_, i) => (
                <div key={i} className="border border-white/25" />
              ))}
            </div>
          )}

          {/* Shutter flash */}
          {flashFx && (
            <div className="pointer-events-none absolute inset-0 bg-white/60" />
          )}

          {/* Watermark Overlay */}
          {templateId !== 'none' && (
            <div
              onClick={() => setShowEditSheet(true)}
              style={{ opacity, color: fontColor }}
              className={`absolute inset-x-0 bottom-0 pt-14 pb-3 px-3.5 bg-gradient-to-t from-black/65 via-black/30 to-transparent cursor-pointer ${
                templateId === 'watermark_tengah' ? 'text-center' : 'text-left'
              }`}
            >
              <div
                className={
                  activeTpl?.cardStyle
                    ? 'p-2.5 rounded-xl bg-black/45 backdrop-blur-[2px] border border-white/15'
                    : ''
                }
              >
                {templateId === 'watermark_tengah' ? (
                  <div className="text-4xl font-black tracking-tight drop-shadow">
                    {formatIndoTime(now)}
                  </div>
                ) : (
                  effectiveTitle && (
                    <div className="mb-1">
                      <div className="text-lg font-black leading-tight drop-shadow">
                        {effectiveTitle}
                      </div>
                      <div
                        className="h-[2px] w-44 mt-1 opacity-75"
                        style={{ backgroundColor: activeTpl?.accent || '#14B8A6' }}
                      />
                    </div>
                  )
                )}
                <div className="text-[11px] font-semibold leading-snug space-y-0.5 drop-shadow">
                  {showTime && templateId !== 'watermark_tengah' && (
                    <div>Waktu: {formatIndoTime(now)}</div>
                  )}
                  {showDate && <div>Tanggal: {formatIndoDate(now)}</div>}
                  {showAddr && <div className="line-clamp-2">Lokasi: {address}</div>}
                  {showCoords && <div>Koordinat: {coords}</div>}
                  {showAlt && altitude && <div>Ketinggian: {altitude}</div>}
                  {officer.trim() && <div>Petugas: {officer}</div>}
                  {company.trim() && <div>Tim/Perusahaan: {company}</div>}
                  {note.trim() && <div>Catatan: {note}</div>}
                  {tag.trim() && <div className="text-emerald-300">{tag}</div>}
                  {showCode && (
                    <div className="flex items-center gap-1 pt-0.5 font-mono text-[10px]">
                      <CheckCircle2 className="w-3 h-3 text-emerald-400 shrink-0" />
                      <span>Kode Foto: {photoCode}</span>
                    </div>
                  )}
                </div>
              </div>
            </div>
          )}

          {/* Floating Edit Button */}
          <button
            onClick={() => setShowEditSheet(true)}
            className="absolute right-3 bottom-3 w-9 h-9 rounded-full bg-black/60 border border-white/30 text-white flex items-center justify-center"
            title="Edit Tanda Air"
          >
            <Edit3 className="w-4 h-4" />
          </button>
        </div>

        {toast && (
          <div className="absolute top-3 left-1/2 -translate-x-1/2 px-4 py-1.5 rounded-full bg-slate-900/90 text-white text-xs font-bold shadow-lg">
            {toast}
          </div>
        )}
      </div>

      {/* Zoom Bar */}
      <div className="bg-black py-1.5 px-4 flex items-center justify-center gap-2 shrink-0">
        {[1, 2, 3, 5].map((z) => (
          <button
            key={z}
            onClick={() => setZoom(z)}
            className={`px-2.5 py-0.5 rounded-full text-xs font-extrabold transition ${
              Math.abs(zoom - z) < 0.2
                ? 'bg-teal-500 text-white'
                : 'bg-white/15 text-white/80'
            }`}
          >
            {z}×
          </button>
        ))}
        <input
          type="range"
          min={1}
          max={5}
          step={0.1}
          value={zoom}
          onChange={(e) => setZoom(Number(e.target.value))}
          className="w-24 accent-teal-500 ml-1"
        />
      </div>

      {/* Bottom Controls */}
      <div className="bg-white dark:bg-slate-900 border-t border-slate-200 dark:border-slate-800 px-6 py-3 pb-[calc(0.75rem+env(safe-area-inset-bottom))] flex items-center justify-around shrink-0">
        {/* Foto Lokal */}
        <button
          onClick={() => {
            if (capturedPhotos.length > 0) {
              setViewerIdx(0);
              setShowLocalViewer(true);
            } else {
              galleryInputRef.current?.click();
            }
          }}
          className="flex flex-col items-center gap-1"
        >
          <div className="relative w-11 h-11 rounded-xl overflow-hidden bg-slate-100 dark:bg-slate-800 border-2 border-teal-500/70 flex items-center justify-center">
            {capturedPhotos[0] ? (
              <img
                src={capturedPhotos[0]}
                alt=""
                className="w-full h-full object-cover"
              />
            ) : (
              <ImageIcon className="w-5 h-5" />
            )}
          </div>
          <span className="text-[11px] font-bold">Foto Lokal</span>
        </button>

        {/* Shutter */}
        <button
          onClick={capturePhoto}
          className="w-16 h-16 rounded-full border-4 border-teal-500 p-1 active:scale-95 transition"
          aria-label="Ambil Foto"
        >
          <div className="w-full h-full rounded-full bg-teal-500" />
        </button>

        {/* Templat */}
        <button
          onClick={() => setShowTemplateSheet(true)}
          className="flex flex-col items-center gap-1"
        >
          <div className="w-11 h-11 rounded-xl bg-slate-100 dark:bg-slate-800 border border-slate-300 dark:border-slate-700 flex items-center justify-center">
            <LayoutGrid className="w-5 h-5" />
          </div>
          <span className="text-[11px] font-bold">Templat</span>
        </button>
      </div>

      {/* Sheet: Edit Tanda Air */}
      {showEditSheet && (
        <div
          className="fixed inset-0 z-50 bg-black/70 flex items-end justify-center"
          onClick={() => setShowEditSheet(false)}
        >
          <div
            className="w-full max-w-md max-h-[85dvh] rounded-t-3xl bg-white dark:bg-slate-900 flex flex-col overflow-hidden"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between px-4 py-3 border-b border-slate-200 dark:border-slate-800">
              <button onClick={() => setShowEditSheet(false)} className="p-1">
                <X className="w-5 h-5" />
              </button>
              <h3 className="font-extrabold text-sm">Edit tanda air</h3>
              <button
                onClick={() => setShowEditSheet(false)}
                className="px-3.5 py-1 rounded-xl bg-teal-500 text-white text-xs font-extrabold"
              >
                Simpan
              </button>
            </div>

            <div className="overflow-y-auto p-4 space-y-3 text-xs">
              <div className="grid grid-cols-1 gap-2">
                <input
                  placeholder="Subjek / Judul (opsional)"
                  value={subject}
                  onChange={(e) => setSubject(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-slate-800"
                />
                <input
                  placeholder="Nama Petugas (opsional)"
                  value={officer}
                  onChange={(e) => setOfficer(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-slate-800"
                />
                <input
                  placeholder="Perusahaan / Tim (opsional)"
                  value={company}
                  onChange={(e) => setCompany(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-slate-800"
                />
                <input
                  placeholder="Catatan (opsional)"
                  value={note}
                  onChange={(e) => setNote(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-slate-800"
                />
                <input
                  placeholder="Tag, mis. #area #tim (opsional)"
                  value={tag}
                  onChange={(e) => setTag(e.target.value)}
                  className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-slate-800"
                />
              </div>

              <div className="grid grid-cols-2 gap-2 pt-1">
                {[
                  ['Waktu', showTime, setShowTime],
                  ['Tanggal', showDate, setShowDate],
                  ['Lokasi', showAddr, setShowAddr],
                  ['Koordinat', showCoords, setShowCoords],
                  ['Ketinggian', showAlt, setShowAlt],
                  ['Kode Foto', showCode, setShowCode],
                ].map(([label, val, setter]) => (
                  <label
                    key={label as string}
                    className="flex items-center gap-2 p-2.5 rounded-xl bg-slate-100 dark:bg-slate-800 font-semibold cursor-pointer"
                  >
                    <input
                      type="checkbox"
                      checked={val as boolean}
                      onChange={(e) =>
                        (setter as (v: boolean) => void)(e.target.checked)
                      }
                      className="accent-teal-500 w-4 h-4"
                    />
                    {label as string}
                  </label>
                ))}
              </div>

              <div className="flex items-center gap-3 pt-1">
                <span className="font-bold w-24">Transparansi</span>
                <input
                  type="range"
                  min={0.3}
                  max={1}
                  step={0.05}
                  value={opacity}
                  onChange={(e) => setOpacity(Number(e.target.value))}
                  className="flex-1 accent-teal-500"
                />
                <span className="font-bold">{Math.round(opacity * 100)}%</span>
              </div>

              <div className="flex items-center justify-between pt-1">
                <span className="font-bold">Warna Font</span>
                <div className="flex gap-2">
                  {FONT_COLORS.map((c) => (
                    <button
                      key={c}
                      onClick={() => setFontColor(c)}
                      style={{ backgroundColor: c }}
                      className={`w-6 h-6 rounded-full border-2 ${
                        fontColor === c ? 'border-teal-500 scale-110' : 'border-slate-400'
                      }`}
                    />
                  ))}
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Sheet: Templat */}
      {showTemplateSheet && (
        <div
          className="fixed inset-0 z-50 bg-black/70 flex items-end justify-center"
          onClick={() => setShowTemplateSheet(false)}
        >
          <div
            className="w-full max-w-md max-h-[65dvh] rounded-t-3xl bg-white dark:bg-slate-900 flex flex-col overflow-hidden"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between px-4 py-3 border-b border-slate-200 dark:border-slate-800">
              <button
                onClick={() => setTemplateId('none')}
                className={`text-xs font-bold px-2.5 py-1 rounded-lg ${
                  templateId === 'none' ? 'bg-teal-500 text-white' : 'text-slate-500'
                }`}
              >
                Tanpa Watermark
              </button>
              <h3 className="font-extrabold text-sm">Templat</h3>
              <button onClick={() => setShowTemplateSheet(false)}>
                <X className="w-5 h-5" />
              </button>
            </div>
            <div className="p-4 grid grid-cols-2 gap-3 overflow-y-auto">
              {TEMPLATES.map((t) => {
                const active = templateId === t.id;
                return (
                  <button
                    key={t.id}
                    onClick={() => {
                      setTemplateId(t.id);
                      setShowTemplateSheet(false);
                    }}
                    className={`p-3 rounded-2xl text-left border-2 transition ${
                      active
                        ? 'border-teal-500 bg-teal-500/10'
                        : 'border-slate-200 dark:border-slate-800 bg-slate-100 dark:bg-slate-800/70'
                    }`}
                  >
                    <div
                      className="w-3 h-3 rounded-full mb-2"
                      style={{ backgroundColor: t.accent }}
                    />
                    <div className="text-xs font-extrabold">{t.name}</div>
                  </button>
                );
              })}
            </div>
          </div>
        </div>
      )}

      {/* Modal: Foto Lokal Viewer */}
      {showLocalViewer && capturedPhotos[viewerIdx] && (
        <div className="fixed inset-0 z-50 bg-slate-950 flex flex-col">
          <div className="flex items-center justify-between p-3 text-white">
            <button onClick={() => setShowLocalViewer(false)} className="p-2">
              <X className="w-6 h-6" />
            </button>
            <span className="text-xs font-bold">
              Foto Lokal ({viewerIdx + 1}/{capturedPhotos.length})
            </span>
            <button
              onClick={() => {
                const a = document.createElement('a');
                a.href = capturedPhotos[viewerIdx];
                a.download = `FotoMark_${Date.now()}.jpg`;
                a.click();
              }}
              className="p-2 text-teal-400"
            >
              <Download className="w-5 h-5" />
            </button>
          </div>
          <div className="flex-1 flex items-center justify-center p-2 overflow-hidden">
            <img
              src={capturedPhotos[viewerIdx]}
              alt=""
              className="max-h-full max-w-full object-contain"
            />
          </div>
          <div className="flex items-center justify-around p-3 border-t border-slate-800 text-white text-xs font-bold">
            <button
              disabled={viewerIdx <= 0}
              onClick={() => setViewerIdx((i) => Math.max(0, i - 1))}
              className="px-3 py-1.5 rounded-xl bg-slate-800 disabled:opacity-30"
            >
              Sebelumnya
            </button>
            <button
              onClick={() => {
                setCapturedPhotos((prev) => prev.filter((_, i) => i !== viewerIdx));
                if (capturedPhotos.length <= 1) setShowLocalViewer(false);
                else setViewerIdx((i) => Math.max(0, i - 1));
              }}
              className="px-3 py-1.5 rounded-xl bg-red-500/20 text-red-400 flex items-center gap-1"
            >
              <Trash2 className="w-4 h-4" /> Hapus
            </button>
            <button
              disabled={viewerIdx >= capturedPhotos.length - 1}
              onClick={() =>
                setViewerIdx((i) => Math.min(capturedPhotos.length - 1, i + 1))
              }
              className="px-3 py-1.5 rounded-xl bg-slate-800 disabled:opacity-30"
            >
              Berikutnya
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
