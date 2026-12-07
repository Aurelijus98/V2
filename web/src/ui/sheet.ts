// Bottom sheet (mobilus) / šoninis skydelis (desktop).
// Mobiliajame dvi padėtys kaip Apple/Google Maps: „mid“ (~60 % ekrano – nuotrauka, pavadinimas, veiksmai, žemėlapis dar matosi)
// ir „full“ (visas turinys, slenkamas). Tempiant aukštyn – full, žemyn – mid, dar žemyn – uždaro.
const el = document.getElementById('sheet')!;
const content = el.querySelector('.content') as HTMLElement;
const grip = el.querySelector('.grip') as HTMLElement;
let onClose: (() => void) | null = null;
type Size = 'mid' | 'full';
let size: Size = 'mid';
const mobile = () => innerWidth < 760;

// saugi zona viršuje (įpjova) pikseliais – CSS env() JS'e tiesiogiai neperskaitomas
let satPx = -1;
const sat = () => {
  if (satPx < 0) { const p = document.createElement('div'); p.style.cssText = 'position:fixed;height:env(safe-area-inset-top);visibility:hidden'; document.body.append(p); satPx = p.offsetHeight; p.remove(); }
  return satPx;
};
const padB = () => parseFloat(getComputedStyle(el).paddingBottom) || 0;
const natural = () => content.scrollHeight + padB();
const fullH = () => Math.min(natural(), innerHeight - sat() - 64);
const midH = () => Math.min(natural(), Math.round(innerHeight * 0.6), fullH());

function setSize(s: Size) {
  size = s; el.dataset.size = s;
  el.style.height = mobile() ? (s === 'full' ? fullH() : midH()) + 'px' : '';
}
export const expandSheet = () => { if (el.classList.contains('open') && mobile()) setSize('full'); };
(window as any).__sheetExpand = expandSheet; // testams

export function openSheet(node: HTMLElement | string, close?: () => void) {
  onClose?.(); onClose = close ?? null;
  content.replaceChildren(); if (typeof node === 'string') content.innerHTML = node; else content.append(node);
  content.scrollTop = 0;
  el.style.transform = '';
  setSize('mid');
  el.classList.add('open'); el.setAttribute('aria-hidden', 'false');
  document.body.classList.add('sheet-open');
  if (content.firstElementChild) ro.observe(content.firstElementChild);
}
export function closeSheet() {
  if (!el.classList.contains('open')) return;
  el.classList.remove('open'); el.setAttribute('aria-hidden', 'true');
  el.style.transform = '';
  document.body.classList.remove('sheet-open');
  ro.disconnect();
  const cb = onClose; onClose = null; cb?.();
}
/** Kiek ekrano apačios užima atidarytas skydelis (mobiliajame) – žemėlapio centrui paslinkti. */
export const sheetHeight = () => (el.classList.contains('open') && mobile() ? parseFloat(el.style.height) || el.getBoundingClientRect().height : 0);

// turinys keičiasi (įsikėlė komentarai, „Read more“) → aukštis prisitaiko (mid lieka ne aukštesnis nei 60 %)
let dragging = false;
const ro = new ResizeObserver(() => { if (!dragging && el.classList.contains('open')) setSize(size); });
addEventListener('resize', () => { if (el.classList.contains('open')) setSize(size); });

el.querySelector('.close')!.addEventListener('click', closeSheet);
addEventListener('keydown', e => { if (e.key === 'Escape' && !document.getElementById('lightbox')) closeSheet(); });
grip.addEventListener('click', () => setSize(size === 'mid' ? 'full' : 'mid'));
// pelė / touchpad siauram lange: slenkant žemyn iš mid – išsiskleidžia
el.addEventListener('wheel', e => { if (mobile() && size === 'mid' && e.deltaY > 0 && natural() > midH() + 4) { e.preventDefault(); setSize('full'); } }, { passive: false });

// --- tempimas pirštu ---
let y0 = 0, h0 = 0, lastY = 0, lastT = 0, vel = 0, h = 0, mode: 0 | 1 | 2 = 2; // 0 dar nežinia, 1 tempiam skydelį, 2 naršyklės slinkimas
el.addEventListener('touchstart', e => {
  mode = 2;
  if (!mobile() || e.touches.length !== 1 || (e.target as HTMLElement).closest('input,textarea,select')) return;
  y0 = lastY = e.touches[0].clientY; lastT = e.timeStamp; vel = 0;
  h0 = h = el.getBoundingClientRect().height; mode = 0;
}, { passive: true });
el.addEventListener('touchmove', e => {
  if (mode === 2) return;
  const y = e.touches[0].clientY, dy = y - y0;
  if (mode === 0) {
    if (Math.abs(dy) < 6) return;
    const canGrow = size === 'mid' && natural() > midH() + 4;
    mode = canGrow || (dy > 0 && content.scrollTop <= 0) || (size === 'mid' && dy > 0) ? 1 : 2;
    if (mode === 2) return;
    dragging = true; el.style.transition = 'none';
  }
  e.preventDefault();
  const dt = e.timeStamp - lastT; if (dt > 0) vel = 0.7 * vel + 0.3 * ((y - lastY) / dt);
  lastY = y; lastT = e.timeStamp;
  const m = midH(), f = fullH();
  h = Math.min(f + 24, h0 - dy);
  if (h > f) h = f + (h - f) * 0.3; // guminis pasipriešinimas viršuje
  // žemiau mid nebetrumpinam turinio – visas skydelis slysta žemyn (uždarymui)
  if (h >= m) { el.style.height = h + 'px'; el.style.transform = ''; }
  else { el.style.height = m + 'px'; el.style.transform = `translateY(${m - h}px)`; }
}, { passive: false });
const endDrag = (cancel: boolean) => {
  if (mode !== 1) { mode = 2; return; }
  mode = 2; dragging = false; el.style.transition = '';
  const m = midH(), f = fullH();
  // uždaro tik iš mid (iš full greitas mostas žemyn grąžina į mid, nebent nutempta labai žemai)
  const fromMid = size === 'mid';
  if (!cancel && (h < m * (fromMid ? 0.72 : 0.45) || (fromMid && vel > 0.8 && h < m + 8))) { closeSheet(); return; }
  el.style.transform = '';
  const next: Size = cancel ? size : vel < -0.35 ? 'full' : vel > 0.35 ? 'mid' : h > (m + f) / 2 ? 'full' : 'mid';
  setSize(next);
  if (next === 'mid') content.scrollTo({ top: 0, behavior: 'smooth' });
};
el.addEventListener('touchend', () => endDrag(false));
el.addEventListener('touchcancel', () => endDrag(true));

// --- nuotrauka per visą ekraną ---
export function openLightbox(src: string, alt = '') {
  document.getElementById('lightbox')?.remove();
  const lb = document.createElement('div'); lb.id = 'lightbox'; lb.setAttribute('role', 'dialog'); lb.setAttribute('aria-label', alt || 'Photo');
  const img = document.createElement('img'); img.alt = alt; img.decoding = 'async'; img.src = src;
  const x = document.createElement('button'); x.className = 'close'; x.ariaLabel = 'Close'; x.textContent = '✕';
  lb.append(img, x);
  const shut = () => { lb.classList.remove('in'); setTimeout(() => lb.remove(), 220); removeEventListener('keydown', key); };
  const key = (e: KeyboardEvent) => { if (e.key === 'Escape') shut(); };
  lb.addEventListener('click', shut); addEventListener('keydown', key);
  document.body.append(lb); requestAnimationFrame(() => lb.classList.add('in'));
}

export function toast(msg: string, ms = 2800) {
  const t = document.getElementById('toast')!; t.textContent = msg; t.hidden = false;
  clearTimeout((t as any)._h); (t as any)._h = setTimeout(() => (t.hidden = true), ms);
}

export const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
