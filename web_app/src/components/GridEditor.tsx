import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  ArrowLeftRight,
  Download,
  FlipHorizontal2,
  ImagePlus,
  Moon,
  Plus,
  RefreshCw,
  RotateCw,
  Settings,
  Sun,
  Trash2,
  Type,
  ZoomIn,
  ZoomOut,
} from 'lucide-react';

interface GridEditorProps {
  isDark: boolean;
  onToggleTheme: () => void;
  onBack: () => void;
}

interface PhotoItem {
  id: string;
  url: string;
  img: HTMLImageElement;
  scale: number;
  panX: number; // normalized fraction of cell width
  panY: number; // normalized fraction of cell height
  rotation: number; // 0, 90, 180, 270
  flipX: boolean;
}

interface TextOverlay {
  id: string;
  text: string;
  x: number; // 0..1
  y: number; // 0..1
  fontSize: number;
  color: string;
  bgColor: string;
}

type RatioKey = '1:1' | '4:5' | '3:4' | '4:3' | '9:16' | '16:9';
type TabKey = 'layout' | 'margin' | 'ratio' | 'bg' | 'text';

const RATIOS: { key: RatioKey; label: string; w: number; h: number }[] = [
  { key: '1:1', label: '1:1', w: 1, h: 1 },
  { key: '4:5', label: '4:5', w: 4, h: 5 },
  { key: '3:4', label: '3:4', w: 3, h: 4 },
  { key: '4:3', label: '4:3', w: 4, h: 3 },
  { key: '9:16', label: '9:16', w: 9, h: 16 },
  { key: '16:9', label: '16:9', w: 16, h: 9 },
];

const BG_COLORS = [
  '#FFFFFF',
  '#0F172A',
  '#1E293B',
  '#E2E8F0',
  '#14B8A6',
  '#10B981',
  '#0284C7',
  '#F59E0B',
];

const MAX_PHOTOS = 50;

function computeRows(count: number, mode: string): number[] {
  if (count <= 0) return [];
  if (count === 1) return [1];
  if (mode === 'hero' && count >= 3) {
    const rest = count - 1;
    const cols = Math.min(rest, 4);
    const rows: number[] = [1];
    let left = rest;
    while (left > 0) {
      const take = Math.min(left, cols);
      rows.push(take);
      left -= take;
    }
    return rows;
  }
  if (mode === 'strips') return Array.from({ length: count }, () => 1);

  let cols = Math.ceil(Math.sqrt(count));
  if (mode === 'c2') cols = 2;
  else if (mode === 'c3') cols = 3;
  else if (mode === 'c4') cols = 4;
  else if (mode === 'c5') cols = 5;

  const numRows = Math.ceil(count / cols);
  const base = Math.floor(count / numRows);
  const rem = count % numRows;
  const rows: number[] = [];
  for (let r = 0; r < numRows; r++) {
    rows.push(base + (r < rem ? 1 : 0));
  }
  return rows;
}

export default function GridEditor({
  isDark,
  onToggleTheme,
  onBack,
}: GridEditorProps) {
  const fileInputRef = useRef<HTMLInputElement>(null);
  const replaceInputRef = useRef<HTMLInputElement>(null);
  const canvasWrapRef = useRef<HTMLDivElement>(null);

  const [photos, setPhotos] = useState<PhotoItem[]>([]);
  const [selectedIdx, setSelectedIdx] = useState<number | null>(null);
  const [swapSourceIdx, setSwapSourceIdx] = useState<number | null>(null);
  const [activeTab, setActiveTab] = useState<TabKey>('layout');

  const [layoutMode, setLayoutMode] = useState<string>('auto');
  const [ratioKey, setRatioKey] = useState<RatioKey>(
    () => (localStorage.getItem('gtm_grid_ratio') as RatioKey) || '1:1'
  );
  const [outerMargin, setOuterMargin] = useState<number>(() =>
    Number(localStorage.getItem('gtm_grid_outer') ?? 6)
  );
  const [innerGap, setInnerGap] = useState<number>(() =>
    Number(localStorage.getItem('gtm_grid_gap') ?? 4)
  );
  const [cornerRadius, setCornerRadius] = useState<number>(() =>
    Number(localStorage.getItem('gtm_grid_radius') ?? 4)
  );
  const [bgColor, setBgColor] = useState<string>(
    () => localStorage.getItem('gtm_grid_bg') || '#FFFFFF'
  );

  // Garis bantu sejajar (Sisi & Tengah) khusus foto
  const [snapEdge, setSnapEdge] = useState(true);
  const [snapCenter, setSnapCenter] = useState(true);
  const [showGuideDialog, setShowGuideDialog] = useState(false);
  const [activeGuides, setActiveGuides] = useState<{
    cx: boolean;
    cy: boolean;
    l: boolean;
    r: boolean;
    t: boolean;
    b: boolean;
  }>({ cx: false, cy: false, l: false, r: false, t: false, b: false });

  // Text overlays
  const [texts, setTexts] = useState<TextOverlay[]>([]);
  const [selectedTextId, setSelectedTextId] = useState<string | null>(null);
  const [isExporting, setIsExporting] = useState(false);
  const [toast, setToast] = useState<string | null>(null);

  // Dragging state for full-canvas photo pan
  const dragStateRef = useRef<{
    type: 'photo' | 'text';
    idx: number;
    textId?: string;
    startX: number;
    startY: number;
    origPanX: number;
    origPanY: number;
  } | null>(null);

  useEffect(() => {
    localStorage.setItem('gtm_grid_ratio', ratioKey);
    localStorage.setItem('gtm_grid_outer', String(outerMargin));
    localStorage.setItem('gtm_grid_gap', String(innerGap));
    localStorage.setItem('gtm_grid_radius', String(cornerRadius));
    localStorage.setItem('gtm_grid_bg', bgColor);
  }, [ratioKey, outerMargin, innerGap, cornerRadius, bgColor]);

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast(null), 2000);
  };

  const loadFiles = async (fileList: FileList | null, replaceIdx?: number) => {
    if (!fileList || fileList.length === 0) return;
    const files = Array.from(fileList);

    if (replaceIdx !== undefined) {
      const f = files[0];
      const url = URL.createObjectURL(f);
      const img = new Image();
      img.src = url;
      await new Promise((res) => {
        img.onload = res;
        img.onerror = res;
      });
      setPhotos((prev) =>
        prev.map((p, i) =>
          i === replaceIdx
            ? {
                ...p,
                url,
                img,
                scale: 1,
                panX: 0,
                panY: 0,
                rotation: 0,
                flipX: false,
              }
            : p
        )
      );
      return;
    }

    const remaining = MAX_PHOTOS - photos.length;
    if (remaining <= 0) {
      showToast(`Maksimal ${MAX_PHOTOS} foto tercapai.`);
      return;
    }
    const slice = files.slice(0, remaining);
    if (files.length > remaining) {
      showToast(`Batas maksimal ${MAX_PHOTOS} foto. Sisa foto diabaikan.`);
    }

    const loaded: PhotoItem[] = await Promise.all(
      slice.map(
        (f, i) =>
          new Promise<PhotoItem>((resolve) => {
            const url = URL.createObjectURL(f);
            const img = new Image();
            img.onload = () =>
              resolve({
                id: `${Date.now()}_${i}_${Math.random()}`,
                url,
                img,
                scale: 1,
                panX: 0,
                panY: 0,
                rotation: 0,
                flipX: false,
              });
            img.onerror = () =>
              resolve({
                id: `${Date.now()}_${i}_${Math.random()}`,
                url,
                img,
                scale: 1,
                panX: 0,
                panY: 0,
                rotation: 0,
                flipX: false,
              });
            img.src = url;
          })
      )
    );
    setPhotos((prev) => [...prev, ...loaded]);
  };

  const rows = useMemo(
    () => computeRows(photos.length, layoutMode),
    [photos.length, layoutMode]
  );

  const activeRatio = RATIOS.find((r) => r.key === ratioKey) || RATIOS[0];

  const handleCellTap = (idx: number) => {
    setSelectedTextId(null);
    if (swapSourceIdx !== null) {
      if (swapSourceIdx !== idx) {
        setPhotos((prev) => {
          const next = [...prev];
          const tmp = next[swapSourceIdx];
          next[swapSourceIdx] = next[idx];
          next[idx] = tmp;
          return next;
        });
        setSelectedIdx(idx);
        showToast('Posisi foto ditukar');
      }
      setSwapSourceIdx(null);
      return;
    }
    setSelectedIdx(idx);
  };

  const updateSelectedPhoto = (fn: (p: PhotoItem) => PhotoItem) => {
    if (selectedIdx === null) return;
    setPhotos((prev) => prev.map((p, i) => (i === selectedIdx ? fn(p) : p)));
  };

  const handleStagePointerDown = (e: React.PointerEvent) => {
    if (selectedIdx === null || swapSourceIdx !== null) return;
    const p = photos[selectedIdx];
    if (!p) return;
    dragStateRef.current = {
      type: 'photo',
      idx: selectedIdx,
      startX: e.clientX,
      startY: e.clientY,
      origPanX: p.panX,
      origPanY: p.panY,
    };
  };

  const handleStagePointerMove = (e: React.PointerEvent) => {
    const drag = dragStateRef.current;
    if (!drag) return;
    const wrap = canvasWrapRef.current;
    if (!wrap) return;
    const rect = wrap.getBoundingClientRect();

    if (drag.type === 'text' && drag.textId) {
      const dx = (e.clientX - drag.startX) / rect.width;
      const dy = (e.clientY - drag.startY) / rect.height;
      setTexts((prev) =>
        prev.map((t) =>
          t.id === drag.textId
            ? {
                ...t,
                x: Math.min(0.95, Math.max(0.05, drag.origPanX + dx)),
                y: Math.min(0.95, Math.max(0.05, drag.origPanY + dy)),
              }
            : t
        )
      );
      return;
    }

    if (drag.type === 'photo') {
      const p = photos[drag.idx];
      if (!p) return;
      const cellScale = Math.max(rect.width / Math.max(rows[0] || 1, 1), 100);
      let nx = drag.origPanX + (e.clientX - drag.startX) / cellScale;
      let ny = drag.origPanY + (e.clientY - drag.startY) / cellScale;
      let cx = false;
      let cy = false;
      let l = false;
      let r = false;
      let t = false;
      let b = false;

      if (snapCenter) {
        if (Math.abs(nx) < 0.03) {
          nx = 0;
          cx = true;
        }
        if (Math.abs(ny) < 0.03) {
          ny = 0;
          cy = true;
        }
      }
      if (snapEdge) {
        const edge = Math.abs(p.scale - 1) / 2;
        if (edge <= 0.01) {
          if (Math.abs(nx) < 0.035) {
            nx = 0;
            l = true;
            r = true;
          }
          if (Math.abs(ny) < 0.035) {
            ny = 0;
            t = true;
            b = true;
          }
        } else {
          if (Math.abs(nx - edge) < 0.035) {
            nx = edge;
            l = true;
          } else if (Math.abs(nx + edge) < 0.035) {
            nx = -edge;
            r = true;
          }
          if (Math.abs(ny - edge) < 0.035) {
            ny = edge;
            t = true;
          } else if (Math.abs(ny + edge) < 0.035) {
            ny = -edge;
            b = true;
          }
        }
      }

      setActiveGuides({ cx, cy, l, r, t, b });
      setPhotos((prev) =>
        prev.map((item, i) =>
          i === drag.idx ? { ...item, panX: nx, panY: ny } : item
        )
      );
    }
  };

  const handleStagePointerUp = () => {
    dragStateRef.current = null;
    setActiveGuides({ cx: false, cy: false, l: false, r: false, t: false, b: false });
  };

  const addTextOverlay = () => {
    const id = `txt_${Date.now()}`;
    setTexts((prev) => [
      ...prev,
      {
        id,
        text: 'Teks Kolase',
        x: 0.5,
        y: 0.5,
        fontSize: 22,
        color: '#FFFFFF',
        bgColor: 'rgba(15,23,42,0.7)',
      },
    ]);
    setSelectedTextId(id);
    setSelectedIdx(null);
  };

  const exportCollageHD = async () => {
    if (photos.length === 0 || isExporting) return;
    setIsExporting(true);
    try {
      const longSide = 2048;
      const ratio = activeRatio.w / activeRatio.h;
      const outW = ratio >= 1 ? longSide : Math.round(longSide * ratio);
      const outH = ratio >= 1 ? Math.round(longSide / ratio) : longSide;

      const canvas = document.createElement('canvas');
      canvas.width = outW;
      canvas.height = outH;
      const ctx = canvas.getContext('2d')!;

      ctx.fillStyle = bgColor;
      ctx.fillRect(0, 0, outW, outH);

      const scaleFactor = outW / 380;
      const pad = outerMargin * scaleFactor;
      const gap = innerGap * scaleFactor;
      const radius = cornerRadius * scaleFactor;

      const innerW = outW - pad * 2;
      const innerH = outH - pad * 2;
      const numRows = rows.length;
      const rowH = (innerH - gap * (numRows - 1)) / numRows;

      let cursor = 0;
      for (let r = 0; r < numRows; r++) {
        const cols = rows[r];
        const cellW = (innerW - gap * (cols - 1)) / cols;
        const y = pad + r * (rowH + gap);

        for (let c = 0; c < cols; c++) {
          const p = photos[cursor++];
          if (!p) continue;
          const x = pad + c * (cellW + gap);

          ctx.save();
          // Rounded clip
          ctx.beginPath();
          ctx.roundRect(x, y, cellW, rowH, radius);
          ctx.clip();

          // Center transform
          ctx.translate(
            x + cellW / 2 + p.panX * cellW,
            y + rowH / 2 + p.panY * rowH
          );
          ctx.rotate((p.rotation * Math.PI) / 180);
          ctx.scale(p.flipX ? -p.scale : p.scale, p.scale);

          const iw = p.img.naturalWidth || 1;
          const ih = p.img.naturalHeight || 1;
          const rotSwapped = p.rotation % 180 !== 0;
          const targetW = rotSwapped ? rowH : cellW;
          const targetH = rotSwapped ? cellW : rowH;
          const coverScale = Math.max(targetW / iw, targetH / ih);
          const dw = iw * coverScale;
          const dh = ih * coverScale;
          ctx.drawImage(p.img, -dw / 2, -dh / 2, dw, dh);
          ctx.restore();
        }
      }

      // Draw text overlays
      for (const t of texts) {
        const px = t.x * outW;
        const py = t.y * outH;
        const fSize = Math.round(t.fontSize * scaleFactor);
        ctx.save();
        ctx.font = `800 ${fSize}px system-ui, -apple-system, sans-serif`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        const metrics = ctx.measureText(t.text);
        const bw = metrics.width + 24 * scaleFactor;
        const bh = fSize * 1.45;
        if (t.bgColor !== 'transparent') {
          ctx.fillStyle = t.bgColor;
          ctx.beginPath();
          ctx.roundRect(px - bw / 2, py - bh / 2, bw, bh, 10 * scaleFactor);
          ctx.fill();
        }
        ctx.fillStyle = t.color;
        ctx.fillText(t.text, px, py);
        ctx.restore();
      }

      const blob = await new Promise<Blob | null>((res) =>
        canvas.toBlob(res, 'image/jpeg', 0.93)
      );
      if (!blob) throw new Error('Gagal merender kolase');

      const fileName = `GridMark_${Date.now()}.jpg`;
      const file = new File([blob], fileName, { type: 'image/jpeg' });

      if (navigator.canShare && navigator.canShare({ files: [file] })) {
        try {
          await navigator.share({
            files: [file],
            title: 'Kolase Grid & TimeMark',
          });
          showToast('Siap disimpan ke Foto!');
          setIsExporting(false);
          return;
        } catch {
          // User cancelled or fallback to download
        }
      }

      const dlUrl = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = dlUrl;
      a.download = fileName;
      a.click();
      URL.revokeObjectURL(dlUrl);
      showToast('Kolase HD berhasil diunduh!');
    } catch (err) {
      showToast(`Gagal ekspor: ${String(err)}`);
    } finally {
      setIsExporting(false);
    }
  };

  const selectedText = texts.find((t) => t.id === selectedTextId) || null;

  return (
    <div className="h-[100dvh] flex flex-col bg-slate-50 dark:bg-[#0B1117] text-slate-900 dark:text-slate-100 select-none overflow-hidden">
      <input
        ref={fileInputRef}
        type="file"
        accept="image/*"
        multiple
        className="hidden"
        onChange={(e) => {
          loadFiles(e.target.files);
          e.target.value = '';
        }}
      />
      <input
        ref={replaceInputRef}
        type="file"
        accept="image/*"
        className="hidden"
        onChange={(e) => {
          if (selectedIdx !== null) loadFiles(e.target.files, selectedIdx);
          e.target.value = '';
        }}
      />

      {/* Top AppBar */}
      <header className="flex items-center gap-2 px-3 py-2.5 border-b border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 shrink-0">
        <button
          onClick={onBack}
          className="p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800"
        >
          <ArrowLeft className="w-5 h-5" />
        </button>
        <span className="text-sm font-extrabold">
          {photos.length} / {MAX_PHOTOS} Foto
        </span>
        <div className="ml-auto flex items-center gap-1">
          <button
            onClick={() => fileInputRef.current?.click()}
            title="Tambah Foto"
            className="p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800 text-teal-500"
          >
            <ImagePlus className="w-5 h-5" />
          </button>
          <button
            onClick={() => setShowGuideDialog(true)}
            title="Garis Bantu Sejajar"
            className={`p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800 ${
              snapEdge || snapCenter ? 'text-teal-500' : ''
            }`}
          >
            <Settings className="w-5 h-5" />
          </button>
          <button
            onClick={onToggleTheme}
            className="p-2 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800"
          >
            {isDark ? <Sun className="w-4 h-4 text-amber-400" /> : <Moon className="w-4 h-4" />}
          </button>
          <button
            disabled={photos.length === 0 || isExporting}
            onClick={exportCollageHD}
            className="ml-1 px-3.5 py-1.5 rounded-xl bg-teal-500 hover:bg-teal-600 disabled:opacity-40 text-white text-xs font-black flex items-center gap-1.5"
          >
            <Download className="w-3.5 h-3.5" />
            {isExporting ? '...' : 'SIMPAN'}
          </button>
        </div>
      </header>

      {/* Main Canvas Stage (supports dragging/zooming selected photo from anywhere) */}
      <div
        className="flex-1 flex items-center justify-center p-4 overflow-hidden relative touch-none"
        onPointerDown={handleStagePointerDown}
        onPointerMove={handleStagePointerMove}
        onPointerUp={handleStagePointerUp}
        onPointerCancel={handleStagePointerUp}
        onClick={(e) => {
          if (e.target === e.currentTarget) {
            setSelectedIdx(null);
            setSelectedTextId(null);
            setSwapSourceIdx(null);
          }
        }}
      >
        {photos.length === 0 ? (
          <button
            onClick={() => fileInputRef.current?.click()}
            className="flex flex-col items-center justify-center gap-3 p-8 rounded-3xl border-2 border-dashed border-slate-300 dark:border-slate-700 hover:border-teal-500 transition max-w-xs w-full"
          >
            <div className="w-16 h-16 rounded-2xl bg-teal-500/15 flex items-center justify-center">
              <ImagePlus className="w-8 h-8 text-teal-500" />
            </div>
            <div className="text-center">
              <div className="font-extrabold text-base">Pilih 1–50 Foto</div>
              <div className="text-xs text-slate-500 dark:text-slate-400 mt-1">
                Ketuk di sini untuk memilih foto dari Galeri / Photos
              </div>
            </div>
          </button>
        ) : (
          <div
            ref={canvasWrapRef}
            style={{
              aspectRatio: `${activeRatio.w} / ${activeRatio.h}`,
              backgroundColor: bgColor,
              padding: `${outerMargin}px`,
            }}
            className="relative max-h-full max-w-full w-full shadow-2xl overflow-hidden flex flex-col"
          >
            <div
              className="flex-1 flex flex-col"
              style={{ gap: `${innerGap}px` }}
            >
              {(() => {
                let idxCounter = 0;
                return rows.map((cols, rIdx) => (
                  <div
                    key={rIdx}
                    className="flex-1 flex min-h-0"
                    style={{ gap: `${innerGap}px` }}
                  >
                    {Array.from({ length: cols }).map((_, cIdx) => {
                      const idx = idxCounter++;
                      const p = photos[idx];
                      if (!p) return null;
                      const isSel = selectedIdx === idx;
                      const isSwapSrc = swapSourceIdx === idx;
                      return (
                        <div
                          key={p.id}
                          onClick={(e) => {
                            e.stopPropagation();
                            handleCellTap(idx);
                          }}
                          style={{ borderRadius: `${cornerRadius}px` }}
                          className={`relative flex-1 min-w-0 overflow-hidden cursor-pointer ${
                            isSwapSrc
                              ? 'ring-3 ring-emerald-400'
                              : isSel
                              ? 'ring-2 ring-sky-500'
                              : ''
                          }`}
                        >
                          <img
                            src={p.url}
                            alt=""
                            draggable={false}
                            style={{
                              transform: `translate(${p.panX * 100}%, ${p.panY * 100}%) rotate(${p.rotation}deg) scale(${p.flipX ? -p.scale : p.scale}, ${p.scale})`,
                            }}
                            className="w-full h-full object-cover pointer-events-none"
                          />
                          {/* Garis Bantu Sejajar Biru (khusus sel aktif saat digeser) */}
                          {isSel && activeGuides.cx && (
                            <div className="pointer-events-none absolute inset-y-0 left-1/2 w-[1.5px] bg-sky-400" />
                          )}
                          {isSel && activeGuides.cy && (
                            <div className="pointer-events-none absolute inset-x-0 top-1/2 h-[1.5px] bg-sky-400" />
                          )}
                          {isSel && activeGuides.l && (
                            <div className="pointer-events-none absolute inset-y-0 left-0 w-[2px] bg-sky-400" />
                          )}
                          {isSel && activeGuides.r && (
                            <div className="pointer-events-none absolute inset-y-0 right-0 w-[2px] bg-sky-400" />
                          )}
                          {isSel && activeGuides.t && (
                            <div className="pointer-events-none absolute inset-x-0 top-0 h-[2px] bg-sky-400" />
                          )}
                          {isSel && activeGuides.b && (
                            <div className="pointer-events-none absolute inset-x-0 bottom-0 h-[2px] bg-sky-400" />
                          )}
                        </div>
                      );
                    })}
                  </div>
                ));
              })()}
            </div>

            {/* Text Overlays */}
            {texts.map((t) => {
              const sel = selectedTextId === t.id;
              return (
                <div
                  key={t.id}
                  onPointerDown={(e) => {
                    e.stopPropagation();
                    setSelectedTextId(t.id);
                    setSelectedIdx(null);
                    setActiveTab('text');
                    dragStateRef.current = {
                      type: 'text',
                      idx: -1,
                      textId: t.id,
                      startX: e.clientX,
                      startY: e.clientY,
                      origPanX: t.x,
                      origPanY: t.y,
                    };
                  }}
                  style={{
                    left: `${t.x * 100}%`,
                    top: `${t.y * 100}%`,
                    transform: 'translate(-50%, -50%)',
                    fontSize: `${t.fontSize}px`,
                    color: t.color,
                    backgroundColor: t.bgColor,
                  }}
                  className={`absolute px-2.5 py-1 rounded-lg font-extrabold whitespace-nowrap cursor-move ${
                    sel ? 'ring-2 ring-sky-500' : ''
                  }`}
                >
                  {t.text}
                </div>
              );
            })}
          </div>
        )}

        {swapSourceIdx !== null && (
          <div className="absolute bottom-3 left-1/2 -translate-x-1/2 px-4 py-1.5 rounded-full bg-sky-600 text-white text-xs font-bold shadow-lg">
            Ketuk foto lain untuk ditukar posisinya
          </div>
        )}
        {toast && (
          <div className="absolute top-3 left-1/2 -translate-x-1/2 px-4 py-1.5 rounded-full bg-slate-900/90 text-white text-xs font-bold shadow-lg">
            {toast}
          </div>
        )}
      </div>

      {/* Contextual Selected Photo Toolbar */}
      {selectedIdx !== null && photos[selectedIdx] && (
        <div className="flex items-center justify-around px-2 py-2 bg-sky-600 text-white text-[11px] font-bold shrink-0">
          <button
            onClick={() => setSwapSourceIdx(selectedIdx)}
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <ArrowLeftRight className="w-4 h-4" />
            <span>Tukar</span>
          </button>
          <button
            onClick={() => replaceInputRef.current?.click()}
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <RefreshCw className="w-4 h-4" />
            <span>Ganti</span>
          </button>
          <button
            onClick={() =>
              updateSelectedPhoto((p) => ({
                ...p,
                scale: Math.min(4, +(p.scale + 0.25).toFixed(2)),
              }))
            }
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <ZoomIn className="w-4 h-4" />
            <span>Perbesar</span>
          </button>
          <button
            onClick={() =>
              updateSelectedPhoto((p) => ({
                ...p,
                scale: Math.max(0.5, +(p.scale - 0.25).toFixed(2)),
              }))
            }
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <ZoomOut className="w-4 h-4" />
            <span>Perkecil</span>
          </button>
          <button
            onClick={() =>
              updateSelectedPhoto((p) => ({
                ...p,
                rotation: (p.rotation + 90) % 360,
              }))
            }
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <RotateCw className="w-4 h-4" />
            <span>Putar</span>
          </button>
          <button
            onClick={() =>
              updateSelectedPhoto((p) => ({ ...p, flipX: !p.flipX }))
            }
            className="flex flex-col items-center gap-0.5 px-2"
          >
            <FlipHorizontal2 className="w-4 h-4" />
            <span>Balik</span>
          </button>
          <button
            onClick={() => {
              setPhotos((prev) => prev.filter((_, i) => i !== selectedIdx));
              setSelectedIdx(null);
            }}
            className="flex flex-col items-center gap-0.5 px-2 text-red-200"
          >
            <Trash2 className="w-4 h-4" />
            <span>Hapus</span>
          </button>
        </div>
      )}

      {/* Bottom Editor Panel */}
      <div className="bg-white dark:bg-slate-900 border-t border-slate-200 dark:border-slate-800 shrink-0 pb-[env(safe-area-inset-bottom)]">
        <div className="flex items-center justify-around border-b border-slate-200 dark:border-slate-800 px-2">
          {(
            [
              ['layout', 'Tata Letak'],
              ['margin', 'Margin'],
              ['ratio', 'Rasio'],
              ['bg', 'Latar'],
              ['text', 'Teks'],
            ] as [TabKey, string][]
          ).map(([k, label]) => (
            <button
              key={k}
              onClick={() => setActiveTab(k)}
              className={`py-2.5 px-2 text-xs font-extrabold border-b-2 transition ${
                activeTab === k
                  ? 'border-teal-500 text-teal-500'
                  : 'border-transparent text-slate-500 dark:text-slate-400'
              }`}
            >
              {label}
            </button>
          ))}
        </div>

        <div className="p-3 min-h-[96px]">
          {activeTab === 'layout' && (
            <div className="flex gap-2 overflow-x-auto no-scrollbar">
              {[
                ['auto', 'Otomatis'],
                ['c2', '2 Kolom'],
                ['c3', '3 Kolom'],
                ['c4', '4 Kolom'],
                ['c5', '5 Kolom'],
                ['hero', '1 Besar + Bawah'],
                ['strips', 'Memanjang'],
              ].map(([id, label]) => (
                <button
                  key={id}
                  onClick={() => setLayoutMode(id)}
                  className={`shrink-0 px-3.5 py-2 rounded-xl text-xs font-bold border transition ${
                    layoutMode === id
                      ? 'bg-teal-500/15 border-teal-500 text-teal-500'
                      : 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300'
                  }`}
                >
                  {label}
                </button>
              ))}
            </div>
          )}

          {activeTab === 'margin' && (
            <div className="space-y-2 text-xs font-bold">
              <div className="flex items-center gap-3">
                <span className="w-16">Luar</span>
                <input
                  type="range"
                  min={0}
                  max={28}
                  value={outerMargin}
                  onChange={(e) => setOuterMargin(Number(e.target.value))}
                  className="flex-1 accent-teal-500"
                />
                <span className="w-7 text-right">{outerMargin}</span>
              </div>
              <div className="flex items-center gap-3">
                <span className="w-16">Jarak</span>
                <input
                  type="range"
                  min={0}
                  max={24}
                  value={innerGap}
                  onChange={(e) => setInnerGap(Number(e.target.value))}
                  className="flex-1 accent-teal-500"
                />
                <span className="w-7 text-right">{innerGap}</span>
              </div>
              <div className="flex items-center gap-3">
                <span className="w-16">Sudut</span>
                <input
                  type="range"
                  min={0}
                  max={28}
                  value={cornerRadius}
                  onChange={(e) => setCornerRadius(Number(e.target.value))}
                  className="flex-1 accent-teal-500"
                />
                <span className="w-7 text-right">{cornerRadius}</span>
              </div>
            </div>
          )}

          {activeTab === 'ratio' && (
            <div className="flex gap-2 overflow-x-auto no-scrollbar">
              {RATIOS.map((r) => (
                <button
                  key={r.key}
                  onClick={() => setRatioKey(r.key)}
                  className={`shrink-0 px-4 py-2 rounded-xl text-xs font-extrabold border ${
                    ratioKey === r.key
                      ? 'bg-teal-500/15 border-teal-500 text-teal-500'
                      : 'border-slate-200 dark:border-slate-700'
                  }`}
                >
                  {r.label}
                </button>
              ))}
            </div>
          )}

          {activeTab === 'bg' && (
            <div className="flex items-center gap-2.5 overflow-x-auto no-scrollbar py-1">
              {BG_COLORS.map((c) => (
                <button
                  key={c}
                  onClick={() => setBgColor(c)}
                  style={{ backgroundColor: c }}
                  className={`w-9 h-9 rounded-xl shrink-0 border-2 ${
                    bgColor === c
                      ? 'border-teal-500 scale-110'
                      : 'border-slate-300 dark:border-slate-600'
                  }`}
                />
              ))}
            </div>
          )}

          {activeTab === 'text' && (
            <div className="space-y-2">
              <div className="flex items-center gap-2">
                <button
                  onClick={addTextOverlay}
                  className="px-3 py-1.5 rounded-xl bg-teal-500 text-white text-xs font-bold flex items-center gap-1"
                >
                  <Plus className="w-3.5 h-3.5" /> Tambah Teks
                </button>
                {selectedText && (
                  <>
                    <input
                      type="text"
                      value={selectedText.text}
                      onChange={(e) =>
                        setTexts((prev) =>
                          prev.map((t) =>
                            t.id === selectedText.id
                              ? { ...t, text: e.target.value }
                              : t
                          )
                        )
                      }
                      className="flex-1 px-2.5 py-1.5 rounded-xl text-xs bg-slate-100 dark:bg-slate-800 border border-slate-300 dark:border-slate-700"
                    />
                    <button
                      onClick={() => {
                        setTexts((prev) =>
                          prev.filter((t) => t.id !== selectedText.id)
                        );
                        setSelectedTextId(null);
                      }}
                      className="p-1.5 rounded-xl bg-red-500/15 text-red-500"
                    >
                      <Trash2 className="w-4 h-4" />
                    </button>
                  </>
                )}
              </div>
              {selectedText && (
                <div className="flex items-center gap-2 text-xs font-bold">
                  <Type className="w-4 h-4 text-teal-500" />
                  <span>Ukuran</span>
                  <input
                    type="range"
                    min={10}
                    max={64}
                    value={selectedText.fontSize}
                    onChange={(e) =>
                      setTexts((prev) =>
                        prev.map((t) =>
                          t.id === selectedText.id
                            ? { ...t, fontSize: Number(e.target.value) }
                            : t
                        )
                      )
                    }
                    className="flex-1 accent-teal-500"
                  />
                  <span>{selectedText.fontSize}</span>
                </div>
              )}
            </div>
          )}
        </div>
      </div>

      {/* Dialog Pengaturan Garis Bantu Sejajar */}
      {showGuideDialog && (
        <div
          className="fixed inset-0 z-50 bg-black/70 flex items-center justify-center p-4"
          onClick={() => setShowGuideDialog(false)}
        >
          <div
            className="w-full max-w-xs rounded-3xl bg-white dark:bg-slate-900 p-5 border border-slate-200 dark:border-slate-800"
            onClick={(e) => e.stopPropagation()}
          >
            <h3 className="text-base font-extrabold mb-3">
              Pengaturan Garis Bantu
            </h3>
            <label className="flex items-center gap-3 py-2 text-sm font-semibold cursor-pointer">
              <input
                type="checkbox"
                checked={snapEdge}
                onChange={(e) => setSnapEdge(e.target.checked)}
                className="w-4 h-4 accent-sky-500"
              />
              Garis bantu sejajar (Sisi)
            </label>
            <label className="flex items-center gap-3 py-2 text-sm font-semibold cursor-pointer">
              <input
                type="checkbox"
                checked={snapCenter}
                onChange={(e) => setSnapCenter(e.target.checked)}
                className="w-4 h-4 accent-sky-500"
              />
              Garis bantu sejajar (Tengah)
            </label>
            <div className="flex justify-end mt-4">
              <button
                onClick={() => setShowGuideDialog(false)}
                className="px-4 py-1.5 rounded-xl bg-teal-500 text-white text-xs font-extrabold"
              >
                TERAPKAN
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
