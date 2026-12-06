// Socialiniai komponentai: balsavimas, komentarai, dalinimasis, vardo užklausa
import type { Store, Spot, Comment } from '../spots/store';
import { myName, setMyName } from '../spots/store';
import { toast, esc } from './sheet';

export const ago = (iso: string) => {
  const s = (Date.now() - +new Date(iso)) / 1000;
  if (s < 60) return 'now'; if (s < 3600) return Math.floor(s / 60) + 'm'; if (s < 86400) return Math.floor(s / 3600) + 'h';
  if (s < 86400 * 30) return Math.floor(s / 86400) + 'd'; return new Date(iso).toISOString().slice(0, 10);
};
export const fmtDist = (m?: number | null) => m == null ? '' : m < 1000 ? Math.round(m) + ' m' : m < 100000 ? (m / 1000).toFixed(1) + ' km' : Math.round(m / 1000) + ' km';
export const fmtNum = (n: number) => Math.abs(n) >= 10000 ? (n / 1000).toFixed(0) + 'k' : Math.abs(n) >= 1000 ? (n / 1000).toFixed(1) + 'k' : String(n);

// vardo dialogas (pirmą kartą balsuojant / komentuojant / keliant)
export function ensureName(): Promise<boolean> {
  if (myName()) return Promise.resolve(true);
  const dlg = document.getElementById('namedlg') as HTMLDialogElement;
  const inp = dlg.querySelector('input') as HTMLInputElement;
  return new Promise(res => {
    const done = (ok: boolean) => { dlg.close(); if (ok && inp.value.trim()) { setMyName(inp.value); res(true); } else res(false); };
    (dlg.querySelector('form') as HTMLFormElement).onsubmit = e => { e.preventDefault(); done(true); };
    (dlg.querySelector('[data-a=cancel]') as HTMLButtonElement).onclick = () => done(false);
    dlg.showModal(); setTimeout(() => inp.focus(), 50);
  });
}

// ▲ score ▼ (optimistiškai atnaujinama, sinchronizuojama tarp feed ir detalių)
const listeners = new Set<(id: string, score: number, my: number) => void>();
export function onVote(cb: (id: string, score: number, my: number) => void) { listeners.add(cb); return () => listeners.delete(cb); }
/** Tell every vote widget showing this spot about a score / my vote learned elsewhere (e.g. votes loaded after the feed page). */
export function emitVote(id: string, score: number, my: number) { listeners.forEach(l => l(id, score, my)); }

export function voteWidget(s: Spot, store: Store, vertical = false) {
  const el = document.createElement('div'); el.className = 'vote' + (vertical ? ' vertical' : '');
  el.innerHTML = '<button class="up" aria-label="Upvote">▲</button><b></b><button class="down" aria-label="Downvote">▼</button>';
  const [up, num, down] = [el.children[0] as HTMLButtonElement, el.children[1] as HTMLElement, el.children[2] as HTMLButtonElement];
  const paint = () => { num.textContent = fmtNum(s.score); el.classList.toggle('upped', s.my_vote === 1); el.classList.toggle('downed', s.my_vote === -1); };
  const cast = async (v: -1 | 1) => {
    if (!(await ensureName())) return;
    const next = (s.my_vote === v ? 0 : v) as -1 | 0 | 1, prev = { score: s.score, my: s.my_vote };
    s.score += next - s.my_vote; s.my_vote = next; paint(); navigator.vibrate?.(8);
    try { const r = await store.vote(s.id, next); s.score = r.score; s.my_vote = r.my_vote; paint(); listeners.forEach(l => l(s.id, s.score, s.my_vote)); if (next === 1) store.track({ type: 'like', id: s.id }); }
    catch (e: any) { s.score = prev.score; s.my_vote = prev.my; paint(); toast(e.message); }
  };
  up.onclick = e => { e.stopPropagation(); cast(1); }; down.onclick = e => { e.stopPropagation(); cast(-1); };
  const off = onVote((id, sc, my) => { if (id === s.id && (sc !== s.score || my !== s.my_vote)) { s.score = sc; s.my_vote = my; paint(); } });
  (el as any)._cleanup = off;
  paint();
  return Object.assign(el, { upvote: () => s.my_vote !== 1 && cast(1) });
}

export async function shareSpot(s: Spot) {
  const url = location.origin + location.pathname + '?spot=' + encodeURIComponent(s.id);
  try { if (navigator.share) await navigator.share({ title: s.title, text: s.description?.slice(0, 120), url }); else { await navigator.clipboard.writeText(url); toast('Link copied'); } }
  catch { /* atšaukta */ }
}

export function commentsSection(s: Spot, store: Store, onCount?: (n: number) => void) {
  const el = document.createElement('section'); el.className = 'comments';
  el.innerHTML = `<h3>Comments <span class="muted"></span></h3><ul></ul>
    <form><input name="c" maxlength="1000" placeholder="Add a comment, a tip or a memory…" autocomplete="off" /><button class="btn" type="submit">Post</button></form>`;
  const ul = el.querySelector('ul')!, cnt = el.querySelector('h3 span')!, form = el.querySelector('form')!, inp = form.querySelector('input')!;
  const row = (c: Comment) => {
    const li = document.createElement('li'), name = c.author || 'Guest';
    let h = 0; for (const ch of name) h = (h * 31 + ch.charCodeAt(0)) % 360;
    li.innerHTML = `<span class="av" style="background:hsl(${h} 45% 38%)">${esc([...name][0].toUpperCase())}</span><div><b>${esc(name)}</b> <span class="muted">${ago(c.created_at)}</span><p>${esc(c.body)}</p></div>`;
    return li;
  };
  let n = 0;
  store.comments(s.id).then(list => { n = list.length; cnt.textContent = n ? String(n) : ''; ul.replaceChildren(...list.map(row)); if (!n) ul.innerHTML = '<li class="muted empty">Be the first to share what you know about this place.</li>'; });
  form.onsubmit = async e => {
    e.preventDefault(); const body = inp.value.trim(); if (!body) return;
    if (!(await ensureName())) return;
    const btn = form.querySelector('button')!; btn.disabled = true;
    try { const c = await store.comment(s.id, body); ul.querySelector('.empty')?.remove(); ul.append(row(c)); inp.value = ''; n++; cnt.textContent = String(n); s.comments_count = n; onCount?.(n); store.track({ type: 'comment', id: s.id }); }
    catch (er: any) { toast(er.message); } finally { btn.disabled = false; }
  };
  return el;
}
