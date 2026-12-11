import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  ArrowLeftRight,
  Download,
  FlipHorizontal2,
  ImagePlus,
  Lock,
  Maximize2,
  Moon,
  Plus,
  RefreshCw,
  RotateCw,
  Settings,
  Sun,
  Trash2,
  Type,
  Unlock,
} from 'lucide-react';
import { getTemplatesForCount, WebGridTemplate } from '../utils/gridTemplates';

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
  isLocked: boolean;
  fitMode: 'cover' | 'contain';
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

function TemplateWireframe({
  tpl,
  active,
}: {
  tpl: WebGridTemplate;
  active: boolean;
}) {
  return (
    <div
      className={`w-12 h-12 p-1 rounded-lg border-2 flex gap-[2px] transition shrink-0 ${
        tpl.isRowFirst ? 'flex-col' : 'flex-row'
      } ${
        active
          ? 'border-teal-400 bg-teal-500/15'
          : 'border-slate-300 dark:border-slate-700 bg-slate-100 dark:bg-slate-800'
      }`}
    >
      {tpl.groups.map((cnt, gIdx) => (
        <div
          key={gIdx}
          style={{ flexGrow: tpl.groupWeights?.[gIdx] ?? 1 }}
          className={`flex gap-[2px] min-h-0 min-w-0 ${
            tpl.isRowFirst ? 'flex-row' : 'flex-col'
          }`}
        >
          {Array.from({ length: cnt }).map((_, iIdx) => (
            <div
              key={iIdx}
              style={{ flexGrow: tpl.itemWeights?.[gIdx]?.[iIdx] ?? 1 }}
              className={`rounded-[2px] ${
                active
                  ? 'bg-teal-400/80'
                  : 'bg-slate-400/60 dark:bg-slate-600'
              }`}
            />
          ))}
        </div>
      ))}
    </div>
  );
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
  const [templateIndex, setTemplateIndex] = useState<number>(0);

  const [ratioKey, setRatioKey] = useState<RatioKey>(
    () => (localStorage.getItem('gtm_grid_ratio') as RatioKey) || '1:1'
  );
  const [outerMargin, setOuterMargin] = useState<number>(() =>
    Number(localStorage.getItem('gtm_grid_outer') ?? 4)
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

  // Garis bantu sejajar (Sisi & Tengah) khusus foto dalam sel Grid
  const [snapEdge, setSnapEdge] = useState(true);
  const [snapCenter, setSnapCenter] = useState(true);
  const [showGuideDialog, setShowGuideDialog] = useState(false);
  const [activeGuides, setActiveGuides] = useState({
    cx: false,
    cy: false,
    l: false,
    r: false,
    t: false,
    b: false,
  });

  // Text overlays
  const [texts, setTexts] = useState<TextOverlay[]>([]);
  const [selectedTextId, setSelectedTextId] = useState<string | null>(null);
  const [isExporting, setIsExporting] = useState(false);
  const [toast, setToast] = useState<string | null>(null);

  // Multi-touch pointer tracker for silky-smooth 2-finger pinch-zoom + 1-finger pan anywhere on stage
  const pointersRef = useRef<Map<number, { x: number; y: number }>>(new Map());
  const gestureRef = useRef<{
    type: 'photo' | 'text';
    idx: number;
    textId?: string;
    startCenterX: number;
    startCenterY: number;
    startDist: number;
    origPanX: number;
    origPanY: number;
    origScale: number;
    moved: boolean;
  } | null>(null);
  const lastTapRef = useRef<{ idx: number; time: number } | null>(null);

  useEffect(() => {
    localStorage.setItem('gtm_grid_ratio', ratioKey);
    localStorage.setItem('gtm_grid_outer', String(outerMargin));
    localStorage.setItem('gtm_grid_gap', String(innerGap));
    localStorage.setItem('gtm_grid_radius', String(cornerRadius));
    localStorage.setItem('gtm_grid_bg', bgColor);
  }, [ratioKey, outerMargin, innerGap, cornerRadius, bgColor]);

  const templates = useMemo(
    () => getTemplatesForCount(photos.length),
    [photos.length]
  );
  const activeTemplate =
    templates[Math.min(templateIndex, Math.max(0, templates.length - 1))] ||
    null;

  useEffect(() => {
    setTemplateIndex(0);
  }, [photos.length]);

  const showToast = (msg: string) => {
    setToast(msg);
    window.setTimeout(() => setToast(null), 1900);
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
                fitMode: 'cover',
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
            const finish = () =>
              resolve({
                id: `${Date.now()}_${i}_${Math.random()}`,
                url,
                img,
                scale: 1,
                panX: 0,
                panY: 0,
                rotation: 0,
                flipX: false,
                isLocked: false,
                fitMode: 'cover',
              });
            img.onload = finish;
            img.onerror = finish;
            img.src = url;
          })
      )
    );
    setPhotos((prev) => [...prev, ...loaded]);
  };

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

    // Double-tap on same selected cell -> reset zoom/pan or toggle cover/contain (0ms instant select!)
    const now = Date.now();
    if (
      selectedIdx === idx &&
      lastTapRef.current?.idx === idx &&
      now - lastTapRef.current.time < 300
    ) {
      lastTapRef.current = null;
      const cur = photos[idx];
      if (cur && !cur.isLocked) {
        const modified = cur.scale !== 1 || cur.panX !== 0 || cur.panY !== 0;
        updatePhotoAt(idx, (p) =>
          modified
            ? { ...p, scale: 1, panX: 0, panY: 0, fitMode: 'cover' }
            : { ...p, fitMode: p.fitMode === 'cover' ? 'contain' : 'cover' }
        );
      }
      return;
    }
    lastTapRef.current = { idx, time: now };
    setSelectedIdx(idx);
  };

  const updatePhotoAt = (idx: number, fn: (p: PhotoItem) => PhotoItem) => {
    setPhotos((prev) => prev.map((p, i) => (i === idx ? fn(p) : p)));
  };

  const updateSelectedPhoto = (fn: (p: PhotoItem) => PhotoItem) => {
    if (selectedIdx === null) return;
    updatePhotoAt(selectedIdx, fn);
  };

  const getPointerCentroidAndDist = () => {
    const pts = Array.from(pointersRef.current.values());
    if (pts.length === 0) return { cx: 0, cy: 0, dist: 0 };
    if (pts.length === 1) return { cx: pts[0].x, cy: pts[0].y, dist: 0 };
    const cx = (pts[0].x + pts[1].x) / 2;
    const cy = (pts[0].y + pts[1].y) / 2;
    const dist = Math.hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y);
    return { cx, cy, dist };
  };

  const handleStagePointerDown = (e: React.PointerEvent) => {
    pointersRef.current.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (selectedIdx === null || swapSourceIdx !== null) return;
    const p = photos[selectedIdx];
    if (!p || p.isLocked) return;

    const { cx, cy, dist } = getPointerCentroidAndDist();
    gestureRef.current = {
      type: 'photo',
      idx: selectedIdx,
      startCenterX: cx,
      startCenterY: cy,
      startDist: dist,
      origPanX: p.panX,
      origPanY: p.panY,
      origScale: p.scale,
      moved: false,
    };
  };

  const handleStagePointerMove = (e: React.PointerEvent) => {
    if (pointersRef.current.has(e.pointerId)) {
      pointersRef.current.set(e.pointerId, { x: e.clientX, y: e.clientY });
    }
    const g = gestureRef.current;
    if (!g) return;
    const wrap = canvasWrapRef.current;
    if (!wrap) return;
    const rect = wrap.getBoundingClientRect();

    if (g.type === 'text' && g.textId) {
      const dx = (e.clientX - g.startCenterX) / rect.width;
      const dy = (e.clientY - g.startCenterY) / rect.height;
      setTexts((prev) =>
        prev.map((t) =>
          t.id === g.textId
            ? {
                ...t,
                x: Math.min(0.95, Math.max(0.05, g.origPanX + dx)),
                y: Math.min(0.95, Math.max(0.05, g.origPanY + dy)),
              }
            : t
        )
      );
      return;
    }

    if (g.type === 'photo') {
      const p = photos[g.idx];
      if (!p || p.isLocked) return;

      const { cx, cy, dist } = getPointerCentroidAndDist();
      const movePx = Math.hypot(cx - g.startCenterX, cy - g.startCenterY);
      if (movePx > 3 || (g.startDist > 10 && Math.abs(dist - g.startDist) > 3)) {
        g.moved = true;
      }

      let nextScale = g.origScale;
      if (pointersRef.current.size >= 2 && g.startDist > 10 && dist > 10) {
        nextScale = Math.min(6, Math.max(0.25, g.origScale * (dist / g.startDist)));
      }

      const cellScale = Math.max(
        rect.width / Math.max(activeTemplate?.groups[0] || 1, 1),
        110
      );
      let nx = g.origPanX + (cx - g.startCenterX) / cellScale;
      let ny = g.origPanY + (cy - g.startCenterY) / cellScale;

      let gcx = false;
      let gcy = false;
      let l = false;
      let r = false;
      let t = false;
      let b = false;

      if (snapCenter) {
        if (Math.abs(nx) < 0.03) {
          nx = 0;
          gcx = true;
        }
        if (Math.abs(ny) < 0.03) {
          ny = 0;
          gcy = true;
        }
      }
      if (snapEdge) {
        const edge = Math.abs(nextScale - 1) / 2;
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

      setActiveGuides({ cx: gcx, cy: gcy, l, r, t, b });
      updatePhotoAt(g.idx, (item) => ({
        ...item,
        scale: nextScale,
        panX: nx,
        panY: ny,
      }));
    }
  };

  const handleStagePointerUp = (e: React.PointerEvent) => {
    pointersRef.current.delete(e.pointerId);
    if (pointersRef.current.size === 1 && gestureRef.current?.type === 'photo') {
      // Smoothly transition from 2-finger pinch back to 1-finger pan without jumping
      const p = photos[gestureRef.current.idx];
      if (p) {
        const { cx, cy } = getPointerCentroidAndDist();
        gestureRef.current = {
          ...gestureRef.current,
          startCenterX: cx,
          startCenterY: cy,
          startDist: 0,
          origPanX: p.panX,
          origPanY: p.panY,
          origScale: p.scale,
        };
        return;
      }
    }
    if (pointersRef.current.size === 0) {
      gestureRef.current = null;
      setActiveGuides({ cx: false, cy: false, l: false, r: false, t: false, b: false });
    }
  };

  const handleWheelZoom = (e: React.WheelEvent) => {
    if (selectedIdx === null) return;
    const p = photos[selectedIdx];
    if (!p || p.isLocked) return;
    const delta = e.deltaY < 0 ? 1.08 : 0.92;
    updateSelectedPhoto((item) => ({
      ...item,
      scale: Math.min(6, Math.max(0.25, item.scale * delta)),
    }));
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
        bgColor: 'rgba(15,23,42,0.72)',
      },
    ]);
    setSelectedTextId(id);
    setSelectedIdx(null);
  };

  const exportCollageHD = async () => {
    if (!activeTemplate || photos.length === 0 || isExporting) return;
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

      const gCount = activeTemplate.groups.length;
      const gWeights =
        activeTemplate.groupWeights || Array.from({ length: gCount }, () => 1);
      const totalGW = gWeights.reduce((a, b) => a + b, 0);

      let cursor = 0;
      let gOffset = pad;

      for (let g = 0; g < gCount; g++) {
        const itemCount = activeTemplate.groups[g];
        const iWeights =
          activeTemplate.itemWeights?.[g] ||
          Array.from({ length: itemCount }, () => 1);
        const totalIW = iWeights.reduce((a, b) => a + b, 0);

        const gSize = activeTemplate.isRowFirst
          ? ((innerH - gap * (gCount - 1)) * gWeights[g]) / totalGW
          : ((innerW - gap * (gCount - 1)) * gWeights[g]) / totalGW;

        let iOffset = pad;
        for (let i = 0; i < itemCount; i++) {
          const p = photos[cursor++];
          if (!p) continue;
          const iSize = activeTemplate.isRowFirst
            ? ((innerW - gap * (itemCount - 1)) * iWeights[i]) / totalIW
            : ((innerH - gap * (itemCount - 1)) * iWeights[i]) / totalIW;

          const x = activeTemplate.isRowFirst ? iOffset : gOffset;
          const y = activeTemplate.isRowFirst ? gOffset : iOffset;
          const cw = activeTemplate.isRowFirst ? iSize : gSize;
          const ch = activeTemplate.isRowFirst ? gSize : iSize;

          ctx.save();
          ctx.beginPath();
          ctx.roundRect(x, y, cw, ch, radius);
          ctx.clip();

          ctx.translate(
            x + cw / 2 + p.panX * cw,
            y + ch / 2 + p.panY * ch
          );
          ctx.rotate((p.rotation * Math.PI) / 180);
          ctx.scale(p.flipX ? -p.scale : p.scale, p.scale);

          const iw = p.img.naturalWidth || 1;
          const ih = p.img.naturalHeight || 1;
          const rotSwapped = p.rotation % 180 !== 0;
          const targetW = rotSwapped ? ch : cw;
          const targetH = rotSwapped ? cw : ch;
          const fitScale =
            p.fitMode === 'cover'
              ? Math.max(targetW / iw, targetH / ih)
              : Math.min(targetW / iw, targetH / ih);
          const dw = iw * fitScale;
          const dh = ih * fitScale;
          ctx.drawImage(p.img, -dw / 2, -dh / 2, dw, dh);
          ctx.restore();

          iOffset += iSize + gap;
        }
        gOffset += gSize + gap;
      }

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
          // Fallback to download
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

  const selectedPhoto = selectedIdx !== null ? photos[selectedIdx] : null;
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
          {photos.length} Foto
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

      {/* Main Canvas Stage (Full-canvas 2-finger pinch-zoom & pan for selected photo!) */}
      <div
        className="flex-1 flex items-center justify-center p-4 overflow-hidden relative touch-none"
        onPointerDown={handleStagePointerDown}
        onPointerMove={handleStagePointerMove}
        onPointerUp={handleStagePointerUp}
        onPointerCancel={handleStagePointerUp}
        onWheel={handleWheelZoom}
        onClick={(e) => {
          if (e.target === e.currentTarget) {
            setSelectedIdx(null);
            setSelectedTextId(null);
            setSwapSourceIdx(null);
          }
        }}
      >
        {photos.length === 0 || !activeTemplate ? (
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
            className="relative max-h-full max-w-full w-full shadow-2xl overflow-hidden flex"
          >
            <div
              className={`flex-1 flex min-h-0 min-w-0 ${
                activeTemplate.isRowFirst ? 'flex-col' : 'flex-row'
              }`}
              style={{ gap: `${innerGap}px` }}
            >
              {(() => {
                let idxCounter = 0;
                return activeTemplate.groups.map((itemCount, gIdx) => (
                  <div
                    key={gIdx}
                    style={{
                      flexGrow: activeTemplate.groupWeights?.[gIdx] ?? 1,
                      flexBasis: 0,
                      gap: `${innerGap}px`,
                    }}
                    className={`flex min-h-0 min-w-0 ${
                      activeTemplate.isRowFirst ? 'flex-row' : 'flex-col'
                    }`}
                  >
                    {Array.from({ length: itemCount }).map((_, iIdx) => {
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
                            if (gestureRef.current?.moved) return;
                            handleCellTap(idx);
                          }}
                          style={{
                            flexGrow:
                              activeTemplate.itemWeights?.[gIdx]?.[iIdx] ?? 1,
                            flexBasis: 0,
                            borderRadius: `${cornerRadius}px`,
                          }}
                          className={`relative min-w-0 min-h-0 overflow-hidden cursor-pointer ${
                            isSwapSrc
                              ? 'ring-2 ring-emerald-400'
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
                            className={`w-full h-full pointer-events-none ${
                              p.fitMode === 'cover'
                                ? 'object-cover'
                                : 'object-contain'
                            }`}
                          />
                          {p.isLocked && (
                            <div className="absolute top-1.5 left-1.5 p-1 rounded-md bg-black/65 text-amber-300">
                              <Lock className="w-3 h-3" />
                            </div>
                          )}
                          {/* Garis Bantu Sejajar Biru */}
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
                    gestureRef.current = {
                      type: 'text',
                      idx: -1,
                      textId: t.id,
                      startCenterX: e.clientX,
                      startCenterY: e.clientY,
                      startDist: 0,
                      origPanX: t.x,
                      origPanY: t.y,
                      origScale: 1,
                      moved: false,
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

      {/* Contextual Selected Photo Toolbar (matches Flutter app!) */}
      {selectedPhoto && (
        <div className="bg-sky-600 text-white shrink-0">
          {/* Quick Zoom Slider so 1-finger zoom is ALSO effortless */}
          <div className="flex items-center gap-2 px-4 pt-1.5 pb-0.5 text-[10px] font-bold">
            <span>Zoom</span>
            <input
              type="range"
              min={0.3}
              max={5}
              step={0.05}
              disabled={selectedPhoto.isLocked}
              value={selectedPhoto.scale}
              onChange={(e) =>
                updateSelectedPhoto((p) => ({
                  ...p,
                  scale: Number(e.target.value),
                }))
              }
              className="flex-1 accent-white h-1"
            />
            <span className="w-9 text-right">
              {selectedPhoto.scale.toFixed(1)}×
            </span>
          </div>
          <div className="flex items-center justify-around px-1 py-1.5 text-[10.5px] font-bold overflow-x-auto no-scrollbar">
            <button
              onClick={() =>
                updateSelectedPhoto((p) => ({ ...p, isLocked: !p.isLocked }))
              }
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              {selectedPhoto.isLocked ? (
                <Lock className="w-4 h-4 text-amber-300" />
              ) : (
                <Unlock className="w-4 h-4" />
              )}
              <span>{selectedPhoto.isLocked ? 'Terkunci' : 'Kunci'}</span>
            </button>
            <button
              onClick={() => setSwapSourceIdx(selectedIdx)}
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              <ArrowLeftRight className="w-4 h-4" />
              <span>Menukar</span>
            </button>
            <button
              onClick={() => replaceInputRef.current?.click()}
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              <RefreshCw className="w-4 h-4" />
              <span>Ganti</span>
            </button>
            <button
              onClick={() => {
                setPhotos((prev) => prev.filter((_, i) => i !== selectedIdx));
                setSelectedIdx(null);
              }}
              className="flex flex-col items-center gap-0.5 px-2 shrink-0 text-red-200"
            >
              <Trash2 className="w-4 h-4" />
              <span>Hapus</span>
            </button>
            <button
              onClick={() =>
                updateSelectedPhoto((p) => ({
                  ...p,
                  rotation: (p.rotation + 90) % 360,
                }))
              }
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              <RotateCw className="w-4 h-4" />
              <span>Putar</span>
            </button>
            <button
              onClick={() =>
                updateSelectedPhoto((p) => ({ ...p, flipX: !p.flipX }))
              }
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              <FlipHorizontal2 className="w-4 h-4" />
              <span>Balik</span>
            </button>
            <button
              onClick={() =>
                updateSelectedPhoto((p) => ({
                  ...p,
                  fitMode: p.fitMode === 'cover' ? 'contain' : 'cover',
                  panX: 0,
                  panY: 0,
                  scale: 1,
                }))
              }
              className="flex flex-col items-center gap-0.5 px-2 shrink-0"
            >
              <Maximize2 className="w-4 h-4" />
              <span>Paskan</span>
            </button>
          </div>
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
              ['bg', 'Latar belakang'],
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
            <div className="flex gap-2.5 overflow-x-auto no-scrollbar items-center">
              {templates.length === 0 ? (
                <span className="text-xs text-slate-400">
                  Pilih foto terlebih dahulu untuk melihat pilihan tata letak
                </span>
              ) : (
                templates.map((tpl, idx) => (
                  <button
                    key={tpl.id}
                    onClick={() => setTemplateIndex(idx)}
                    className="flex flex-col items-center gap-1 shrink-0"
                  >
                    <TemplateWireframe
                      tpl={tpl}
                      active={idx === templateIndex}
                    />
                    <span
                      className={`text-[10px] font-bold max-w-[60px] truncate ${
                        idx === templateIndex
                          ? 'text-teal-500'
                          : 'text-slate-500 dark:text-slate-400'
                      }`}
                    >
                      {tpl.name}
                    </span>
                  </button>
                ))
              )}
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
