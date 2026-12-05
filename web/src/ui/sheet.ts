// Bottom sheet (mobilus, su swipe žemyn) / šoninis skydelis (desktop)
const el = document.getElementById('sheet')!;
const content = el.querySelector('.content') as HTMLElement;
let onClose: (() => void) | null = null;

export function openSheet(node: HTMLElement | string, close?: () => void) {
  onClose?.(); onClose = close ?? null;
  content.replaceChildren(); if (typeof node === 'string') content.innerHTML = node; else content.append(node);
  content.scrollTop = 0;
  el.classList.add('open'); el.setAttribute('aria-hidden', 'false');
}
export function closeSheet() {
  el.classList.remove('open'); el.setAttribute('aria-hidden', 'true');
  const cb = onClose; onClose = null; cb?.();
}
export const sheetHeight = () => (el.classList.contains('open') && innerWidth < 760 ? el.getBoundingClientRect().height : 0);

el.querySelector('.close')!.addEventListener('click', closeSheet);
addEventListener('keydown', e => { if (e.key === 'Escape') closeSheet(); });

// swipe žemyn uždaro
const grip = el.querySelector('.grip') as HTMLElement;
let y0 = 0, dy = 0, dragging = false;
grip.addEventListener('pointerdown', e => { dragging = true; y0 = e.clientY; dy = 0; grip.setPointerCapture(e.pointerId); el.style.transition = 'none'; });
grip.addEventListener('pointermove', e => { if (!dragging) return; dy = Math.max(0, e.clientY - y0); el.style.transform = `translateY(${dy}px)`; });
grip.addEventListener('pointerup', () => { dragging = false; el.style.transition = ''; el.style.transform = ''; if (dy > 90) closeSheet(); });

export function toast(msg: string, ms = 2800) {
  const t = document.getElementById('toast')!; t.textContent = msg; t.hidden = false;
  clearTimeout((t as any)._h); (t as any)._h = setTimeout(() => (t.hidden = true), ms);
}

export const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
