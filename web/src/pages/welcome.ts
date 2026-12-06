import './pages.css';
import { TOPO_SCENES, type TopoKind } from './topo-scenes';
import { welcomeCopy, pickLang, setLang, type Lang } from './copy';

const SUN = '<svg class="wl-icon-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
const MOON = '<svg class="wl-icon-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/></svg>';
const ARROW = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 8h9M8.5 4.5 12 8l-3.5 3.5"/></svg>';
const COMPASS = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="10"/><path d="m16.2 7.8-2.1 6.3-6.3 2.1 2.1-6.3z"/></svg>';
const CHEVRON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>';
const ICONS = {
  feed: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1.072-2.143-.224-4.054 2-6 .5 2.5 2 4.9 4 6.5 2 1.6 3 3.5 3 5.5a7 7 0 1 1-14 0c0-1.153.433-2.294 1-3a2.5 2.5 0 0 0 2.5 2.5z"/></svg>',
  chat: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M7.9 20A9 9 0 1 0 4 16.1L2 22Z"/></svg>',
  install: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4M7 10l5 5 5-5M12 15V3"/></svg>',
};

const topo = (kind: TopoKind, cls: string) =>
  `<svg class="wl-topo ${cls}" viewBox="0 0 420 420" aria-hidden="true" focusable="false"><use href="#wl-topo-${kind}" width="420" height="420"/></svg>`;
const sprite = () =>
  `<svg width="0" height="0" aria-hidden="true" focusable="false" style="position:absolute"><defs>${Object.entries(TOPO_SCENES)
    .map(([k, body]) => `<symbol id="wl-topo-${k}" viewBox="0 0 420 420">${body}</symbol>`).join('')}</defs></svg>`;
const compass = (style: string) =>
  `<svg class="wl-compass" viewBox="0 0 120 120" fill="none" stroke="currentColor" aria-hidden="true" style="${style}"><path d="M60 8 L67 60 L60 112 L53 60 Z" stroke-width="1.1"/><path d="M8 60 L60 53 L112 60 L60 67 Z" stroke-width=".9"/><path d="M27 27 L62 58 L93 93 L58 62 Z M93 27 L62 62 L27 93 L58 58 Z" stroke-width=".7" opacity=".6"/><path d="M60 8 L67 60 L53 60 Z" fill="currentColor" stroke="none" opacity=".55"/><text x="60" y="5" text-anchor="middle" font-size="9" font-family="ui-monospace,monospace" fill="currentColor" stroke="none">N</text></svg>`;

// ---------- the little globe bot ----------
const BOT = `
<svg class="wl-bot" viewBox="0 0 124 130" aria-hidden="true">
  <ellipse cx="60" cy="123" rx="26" ry="5" fill="rgba(0,0,0,.16)"/>
  <g class="wl-bot-body">
    <line x1="60" y1="20" x2="60" y2="32" stroke="#1f8a57" stroke-width="3"/>
    <circle cx="60" cy="15" r="5" fill="#ffcf5a"/>
    <g class="wl-bot-arm"><path d="M94 62 q16 -6 18 -22" stroke="#1f8a57" stroke-width="7" fill="none" stroke-linecap="round"/><circle cx="112" cy="38" r="6" fill="#ffcf5a"/></g>
    <circle cx="60" cy="66" r="36" fill="#1f8a57"/>
    <path d="M60 30 a36 36 0 0 1 0 72 a26 36 0 0 0 0 -72" fill="#23985f"/>
    <ellipse cx="60" cy="66" rx="15" ry="36" fill="none" stroke="rgba(255,255,255,.35)" stroke-width="2"/>
    <path d="M25 66 h70" stroke="rgba(255,255,255,.35)" stroke-width="2"/>
    <g class="wl-bot-eyes">
      <circle cx="48" cy="60" r="7.5" fill="#fff"/><circle cx="72" cy="60" r="7.5" fill="#fff"/>
      <circle cx="49.5" cy="61" r="3.4" fill="#0d2417"/><circle cx="73.5" cy="61" r="3.4" fill="#0d2417"/>
    </g>
    <path d="M50 77 q10 8 20 0" stroke="#fff" stroke-width="2.5" fill="none" stroke-linecap="round"/>
  </g>
</svg>`;

// ---------- phone scenes (drawn, theme-aware) ----------
const mapSvg = () => `
<svg viewBox="0 0 200 430" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
  <rect width="200" height="430" fill="var(--wl-map-land)"/>
  <path d="M-10 310 C 50 288 110 336 210 302 L210 430 L-10 430 Z" fill="var(--wl-map-water)"/>
  <rect x="18" y="52" width="72" height="58" rx="8" fill="var(--wl-map-park)"/>
  <rect x="120" y="170" width="60" height="44" rx="6" fill="var(--wl-map-park)"/>
  <g fill="color-mix(in oklab, var(--wl-fg) 9%, transparent)">
    <rect x="16" y="160" width="30" height="22" rx="2"/><rect x="76" y="160" width="26" height="22" rx="2"/>
    <rect x="16" y="242" width="30" height="26" rx="2"/><rect x="76" y="242" width="26" height="26" rx="2"/>
    <rect x="150" y="60" width="30" height="24" rx="2"/><rect x="150" y="96" width="30" height="20" rx="2"/>
    <rect x="16" y="330" width="26" height="22" rx="2"/><rect x="60" y="342" width="24" height="20" rx="2"/>
  </g>
  <g stroke="var(--wl-map-road)" fill="none" stroke-linecap="round">
    <path d="M0 140 H200" stroke-width="7"/><path d="M0 226 H200" stroke-width="5"/>
    <path d="M58 0 V430" stroke-width="6"/><path d="M136 0 V300" stroke-width="4"/>
    <path d="M0 96 H200" stroke-width="3"/><path d="M0 290 H200" stroke-width="3"/>
  </g>
</svg>`;
const pin = (x: number, y: number, label: string, cls = '') =>
  `<span class="wl-pin ${cls}" style="left:${x}%;top:${y}%"><b>${label}</b><i></i></span>`;
const sceneMap = () => `<div class="wl-scene-map">${mapSvg()}${pin(30, 34, 'Eiffel')}${pin(68, 52, 'Petra')}${pin(46, 74, 'Fuji')}<span class="wl-cluster" style="left:74%;top:22%">12</span></div>`;
const sceneSecret = () => `<div class="wl-scene-map">${mapSvg()}<span class="wl-secret-ring" style="left:50%;top:46%"></span>${pin(50, 46, '?', 'wl-pin-secret')}<span class="wl-secret-tag" style="left:50%;top:63%">≈ 300 m</span></div>`;
const sceneFeed = (photo: string, title: string, story: string) => `
<div class="wl-scene-feed">
  <div class="wl-mini-card">
    <img src="${photo}" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer"/>
    <div class="wl-mini-body">
      <span class="wl-mini-chip">📜 History</span>
      <b>${title}</b>
      <p>${story}</p>
      <span class="wl-mini-vote">▲ 128 · 💬 12</span>
    </div>
  </div>
  <div class="wl-mini-card wl-mini-next">
    <div class="wl-mini-photo2"></div>
    <div class="wl-mini-body"><span class="wl-mini-chip">🤫 Secret</span><b>Hidden courtyard</b><p>Behind the old gate…</p></div>
  </div>
</div>`;
const sceneNight = () => {
  let wins = '';
  const bs = [[8, 120, 34], [46, 170, 30], [80, 96, 40], [124, 150, 30], [158, 110, 36]];
  bs.forEach(([x, h, w], bi) => {
    for (let wy = 430 - h + 12; wy < 418; wy += 16)
      for (let wx = x + 5; wx < x + w - 6; wx += 11)
        if ((wx * 7 + wy * 13 + bi * 31) % 10 < 4) wins += `<rect x="${wx}" y="${wy}" width="5" height="7" rx="1" fill="#ffb066" opacity="${0.5 + ((wx + wy) % 5) / 10}"/>`;
  });
  return `
<div class="wl-scene-night">
  <div class="wl-night-sky"><i></i><i></i><i></i><i></i><i></i><span class="wl-moon"></span></div>
  <svg viewBox="0 0 200 430" preserveAspectRatio="xMidYMax slice" aria-hidden="true">
    <g fill="#0c1120">${bs.map(([x, h, w]) => `<rect x="${x}" y="${430 - h}" width="${w}" height="${h}" rx="2"/>`).join('')}
      <path d="M96 334 l4 -34 l4 34 z" fill="#0c1120"/></g>
    ${wins}
    <rect y="424" width="200" height="6" fill="#080d18"/>
  </svg>
  <div class="wl-night-slider"><span>21:40 ☾</span></div>
</div>`;
};
const phone = (inner: string, cls = '') => `<div class="wl-device wl-tilt ${cls}"><div class="wl-screen">${inner}</div></div>`;

// ---------- skyline band ----------
const cityBand = () => {
  let g = '', wins = '';
  let x = 0, i = 0;
  while (x < 1200) {
    const w = 34 + (i * 37) % 52, h = 46 + (i * 53) % 130;
    g += `<rect x="${x}" y="${240 - h}" width="${w}" height="${h}" rx="2"/>`;
    for (let wy = 240 - h + 10; wy < 230; wy += 15)
      for (let wx = x + 5; wx < x + w - 7; wx += 12)
        if ((wx * 7 + wy * 13 + i * 31) % 10 < 3) wins += `<rect x="${wx}" y="${wy}" width="5" height="7" rx="1" fill="#ffb066" opacity=".75"/>`;
    x += w + 6 + (i * 11) % 14; i++;
  }
  return `
<div class="wl-city" aria-hidden="true">
  <svg viewBox="0 0 1200 240" preserveAspectRatio="xMidYMax slice">
    <g fill="var(--wl-topo-ink)">${g}<path d="M300 240 l14 -150 l6 -22 l6 22 l14 150 z M292 160 h44 M286 200 h56" stroke="var(--wl-topo-ink)" stroke-width="5" fill="none"/>
      <path d="M820 240 v-70 a34 34 0 0 1 68 0 v70 z"/></g>
    ${wins}
  </svg>
  ${pin(26, 30, 'Paris')}${pin(70, 42, 'Vilnius')}
</div>`;
};

// ---------- hero prints (real places from our seed) ----------
type Seed = { title: string; lat: number; lon: number; image: string; image_m?: string; thumb?: string; description?: string };
let seedsP: Promise<Seed[]> | null = null;
const seeds = () => (seedsP ||= fetch('./seed-spots.json').then(r => r.json()).catch(() => []));
// seed nuotraukos: 320 / 640 / 1080 px WebP pačioje svetainėje
const thumb = (s: Seed, px: number) => (px <= 320 ? s.thumb : px <= 640 ? s.image_m : null) || s.image;
const coordLabel = (lat: number, lon: number) =>
  `${Math.abs(lat).toFixed(3)}°${lat >= 0 ? 'N' : 'S'} ${Math.abs(lon).toFixed(3)}°${lon >= 0 ? 'E' : 'W'}`;
const printHtml = (s: Seed, i: number) => `
<button class="wl-print wl-print-${i}" data-fly="${s.lon},${s.lat}" aria-label="${s.title}">
  <span class="wl-print-photo"><img src="${thumb(s, 640)}" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer"/></span>
  <span class="wl-print-meta"><b>${s.title}</b><span class="wl-print-where">${coordLabel(s.lat, s.lon)}</span></span>
</button>`;

export type WelcomeEnter = (action?: 'feed' | 'add' | { fly: [number, number] }) => void;

export function mountWelcome(onEnter: WelcomeEnter) {
  if (document.getElementById('wl-top')) return;
  let lang: Lang = pickLang();
  const savedTheme = localStorage.getItem('vm-theme');
  let theme: 'light' | 'dark' = savedTheme === 'light' || savedTheme === 'dark' ? savedTheme
    : matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';

  const root = document.createElement('div');
  root.id = 'wl-top';
  root.className = 'wl';
  document.body.append(root);

  const enter: WelcomeEnter = action => {
    localStorage.setItem('vm-welcomed', '1');
    root.style.transition = 'opacity .35s ease';
    root.style.opacity = '0';
    setTimeout(() => root.remove(), 360);
    document.removeEventListener('keydown', onKey);
    onEnter(action);
  };
  const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') enter(); };
  document.addEventListener('keydown', onKey);

  function render() {
    const t = welcomeCopy[lang];
    root.dataset.theme = theme;
    root.lang = lang;
    root.setAttribute('aria-label', t.brand);
    const cta = () => `
      <div class="wl-cta">
        <button class="wl-btn wl-btn-primary" data-a="start">${t.cta.start} ${ARROW}</button>
        <button class="wl-btn wl-btn-secondary" data-a="feed">${t.cta.feed}</button>
      </div>`;
    const panels: Array<[keyof typeof t.showcase & ('map' | 'secret' | 'stories' | 'light'), boolean, string]> = [
      ['map', true, ''], ['secret', false, ''], ['stories', false, ''], ['light', true, ''],
    ];
    root.innerHTML = `
      ${sprite()}
      <header>
        <div class="wl-bar">
          <a class="wl-brand" href="#wl-top"><img src="./logo.svg" alt="" width="30" height="30"/> ${t.brand}</a>
          <nav class="wl-nav" aria-label="${t.brand}">
            <a href="#wl-how">${t.nav.how}</a>
            <a href="#wl-showcase">${t.nav.features}</a>
          </nav>
          <div class="wl-tools">
            <div class="wl-legend">
              <button class="wl-lang" data-a="lang" aria-label="${t.footer.language}">${lang.toUpperCase()}</button>
              <i class="wl-legend-rule" aria-hidden="true"></i>
              <button class="wl-daynight" data-a="theme" aria-label="${theme === 'dark' ? t.nav.themeToLight : t.nav.themeToDark}">${SUN}${MOON}</button>
            </div>
            <button class="wl-go" data-a="start">${COMPASS} ${t.nav.enter} <svg class="wl-go-arrow" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8h9M8.5 4.5 12 8l-3.5 3.5"/></svg></button>
          </div>
        </div>
      </header>
      <main>
        <div class="wl-hero-wrap">
          <div class="wl-atlas" aria-hidden="true">
            ${topo('town', 'wl-atlas-town')}
            ${topo('river', 'wl-atlas-river')}
            <span class="wl-atlas-coord" style="left:1.5rem;top:1rem">54°41′N · 25°17′E</span>
            <span class="wl-atlas-coord" style="right:1.5rem;bottom:4rem">SHEET 12 · 1:25 000</span>
          </div>
          <div class="wl-prints" data-prints="hero"></div>
          <section class="wl-hero">
            <div class="wl-bot-float">${BOT}</div>
            <span class="wl-pill"><i aria-hidden="true"></i>${t.hero.pill}</span>
            <h1>${t.hero.title}</h1>
            <p class="wl-sub">${t.hero.subtitle}</p>
            ${cta()}
            <p class="wl-note">${t.hero.note}</p>
            <a class="wl-cue" href="#wl-preview" aria-label="${t.preview.label}">${CHEVRON}</a>
          </section>
          ${cityBand()}
        </div>
        <section id="wl-preview" class="wl-section wl-reveal-root" aria-label="${t.preview.label}">
          <div class="wl-card wl-preview wl-reveal" style="--wl-i:0">
            <div class="wl-preview-phone">
              ${phone(`
                <div class="wl-a wl-scene wl-scene-0 wl-d0">${sceneFeed('', 'Eiffel Tower', 'Built for the 1889 World’s Fair…')}</div>
                <div class="wl-a wl-scene wl-d1">${sceneMap()}</div>
                <div class="wl-a wl-scene wl-d2">${sceneNight()}</div>`, 'wl-preview-device')}
            </div>
            <ol class="wl-preview-caps">
              ${t.preview.scenes.map((s, i) => `
                <li class="wl-a wl-cap wl-d${i}">
                  <div class="wl-progress-track"><div class="wl-a wl-progress wl-d${i}"></div></div>
                  <h3>${s.title}</h3><p>${s.text}</p>
                </li>`).join('')}
            </ol>
          </div>
        </section>
        <section class="wl-section wl-reveal-root" aria-labelledby="wl-how">
          ${topo('fields', 'wl-topo-right')}
          <h2 id="wl-how" class="wl-reveal" style="--wl-i:0">${t.how.title}</h2>
          <ol class="wl-how">
            ${t.how.steps.map((s, i) => `<li class="wl-card wl-reveal" style="--wl-i:${i + 1}"><span class="wl-num">${String(i + 1).padStart(2, '0')}</span><p>${s}</p></li>`).join('')}
          </ol>
        </section>
        <section class="wl-section wl-reveal-root" aria-labelledby="wl-showcase">
          ${topo('forest', 'wl-topo-left')}
          ${compass('right:1.5rem;top:5.5rem')}
          <div class="wl-reveal" style="--wl-i:0;display:flex;flex-direction:column;gap:1rem;align-items:center">
            <h2 id="wl-showcase">${t.showcase.title}</h2>
            <p class="wl-lede">${t.showcase.subtitle}</p>
          </div>
          <ul class="wl-panels">
            ${panels.map(([k, wide], i) => {
              const p = t.showcase[k];
              const scene = k === 'map' ? sceneMap() : k === 'secret' ? sceneSecret() : k === 'light' ? sceneNight() : sceneFeed('', 'Petra', 'A city carved into rose-red rock…');
              return `<li class="wl-card wl-panel wl-tilt wl-reveal ${wide ? 'wl-panel-wide' : ''}" style="--wl-i:${i + 1}">
                <div class="wl-panel-text"><h3>${p.title}</h3><p>${p.text}</p></div>
                <div class="wl-panel-phone">${phone(scene)}</div>
              </li>`;
            }).join('')}
          </ul>
          <ul class="wl-small">
            ${t.showcase.small.map((s, i) => `<li class="wl-card wl-reveal" style="--wl-i:${5 + i}"><span class="wl-ico" aria-hidden="true">${[ICONS.feed, ICONS.chat, ICONS.install][i]}</span><div><h3>${s.title}</h3><p>${s.text}</p></div></li>`).join('')}
          </ul>
        </section>
        <section class="wl-section wl-reveal-root" aria-labelledby="wl-creators">
          <div class="wl-card wl-creators wl-reveal" style="--wl-i:0">
            <div><h3 id="wl-creators">${t.creators.title}</h3><p>${t.creators.text}</p></div>
            <button class="wl-btn wl-btn-primary" data-a="add">${t.cta.add}</button>
          </div>
        </section>
        <section class="wl-final wl-reveal-root" aria-labelledby="wl-final">
          <div class="wl-prints wl-prints--final" data-prints="final"></div>
          <div class="wl-reveal wl-final-row" style="--wl-i:0">
            <div class="wl-bot-float">${BOT}</div>
            <h2 id="wl-final">${t.final.title}</h2>
          </div>
          <div class="wl-reveal" style="--wl-i:1">${cta()}</div>
        </section>
      </main>
      <div class="wl-scale" aria-hidden="true"><i><b></b><b></b><b></b><b></b></i><span><em>0</em><em>250</em><em>500 m</em></span></div>
      <footer class="wl-reveal-root">
        <div class="wl-foot wl-reveal">
          <p>${t.footer.copyright}. ${t.footer.rights}</p>
          <div class="wl-foot-links">
            <a href="./privacy.html">${t.footer.privacy}</a>
            <button class="wl-lang" data-a="lang" aria-label="${t.footer.language}">${lang.toUpperCase()}</button>
          </div>
        </div>
      </footer>`;

    root.querySelectorAll<HTMLElement>('[data-a]').forEach(el => {
      el.addEventListener('click', e => {
        const a = el.dataset.a;
        if (a === 'start') { e.preventDefault(); enter(); }
        else if (a === 'feed') { e.preventDefault(); enter('feed'); }
        else if (a === 'add') { e.preventDefault(); enter('add'); }
        else if (a === 'theme') { theme = theme === 'dark' ? 'light' : 'dark'; localStorage.setItem('vm-theme', theme); render(); }
        else if (a === 'lang') { lang = lang === 'en' ? 'lt' : 'en'; setLang(lang); render(); }
      });
    });

    seeds().then(list => {
      if (!root.isConnected || !list.length) return;
      const byTitle = (n: string) => list.find(s => s.title === n);
      const heroNames = ['Eiffel Tower', 'Petra', 'Mount Fuji'];
      const finalNames = ['Grand Canyon', 'Sydney Opera House'];
      const fill = (sel: string, names: string[]) => {
        const box = root.querySelector(sel);
        if (!box) return;
        box.innerHTML = names.map(byTitle).filter(Boolean).map((s, i) => printHtml(s!, i)).join('');
        box.querySelectorAll<HTMLElement>('[data-fly]').forEach(el => el.addEventListener('click', () => {
          const [lon, lat] = el.dataset.fly!.split(',').map(Number);
          enter({ fly: [lon, lat] });
        }));
      };
      fill('[data-prints="hero"]', heroNames);
      fill('[data-prints="final"]', finalNames);
      const feedImg = root.querySelector('.wl-scene-feed img') as HTMLImageElement | null;
      const eiffel = byTitle('Eiffel Tower');
      if (feedImg && eiffel) feedImg.src = thumb(eiffel, 320);
      root.querySelectorAll('.wl-panel .wl-scene-feed img').forEach(img => {
        const petra = byTitle('Petra');
        if (petra) (img as HTMLImageElement).src = thumb(petra, 320);
      });
    });

    const io = new IntersectionObserver(es => es.forEach(x => { if (x.isIntersecting) { x.target.classList.add('wl-in'); io.unobserve(x.target); } }), { root, threshold: 0.12 });
    root.querySelectorAll('.wl-reveal-root').forEach(el => io.observe(el));
    const header = root.querySelector('header')!;
    root.addEventListener('scroll', () => header.classList.toggle('wl-scrolled', root.scrollTop > 8), { passive: true });
    root.scrollTop = 0;
  }
  render();
}

export function welcomeSeen() { return localStorage.getItem('vm-welcomed') === '1'; }