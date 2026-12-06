import './pages.css';
import { TOPO_SCENES, type TopoKind } from './topo-scenes';
import { welcomeCopy, pickLang, setLang, type Lang } from './copy';

const SUN = '<svg class="wl-icon-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
const MOON = '<svg class="wl-icon-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/></svg>';
const ARROW = '<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8h9M8.5 4.5 12 8l-3.5 3.5"/></svg>';
const COMPASS = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="10"/><path d="m16.2 7.8-2.1 6.3-6.3 2.1 2.1-6.3z"/></svg>';
const CHEVRON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>';

const topo = (kind: TopoKind, cls: string) =>
  `<svg class="wl-topo ${cls}" viewBox="0 0 420 420" aria-hidden="true" focusable="false"><use href="#wl-topo-${kind}" width="420" height="420"/></svg>`;
const sprite = () =>
  `<svg width="0" height="0" aria-hidden="true" focusable="false" style="position:absolute"><defs>${Object.entries(TOPO_SCENES)
    .map(([k, body]) => `<symbol id="wl-topo-${k}" viewBox="0 0 420 420">${body}</symbol>`).join('')}</defs></svg>`;
const compass = (style: string) =>
  `<svg class="wl-compass" viewBox="0 0 120 120" fill="none" stroke="currentColor" aria-hidden="true" style="${style}"><path d="M60 8 L67 60 L60 112 L53 60 Z" stroke-width="1.1"/><path d="M8 60 L60 53 L112 60 L60 67 Z" stroke-width=".9"/><path d="M27 27 L62 58 L93 93 L58 62 Z M93 27 L62 62 L27 93 L58 58 Z" stroke-width=".7" opacity=".6"/><path d="M60 8 L67 60 L53 60 Z" fill="currentColor" stroke="none" opacity=".55"/><text x="60" y="5" text-anchor="middle" font-size="9" font-family="ui-monospace,monospace" fill="currentColor" stroke="none">N</text></svg>`;

export type WelcomeEnter = (action?: 'feed' | 'add') => void;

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

  const enter = (action?: 'feed' | 'add') => {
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
    const cta = (extra = '') => `
      <div class="wl-cta ${extra}">
        <button class="wl-btn wl-btn-primary" data-a="start">${t.cta.start} ${ARROW.replace('<svg', '<svg fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"')}</button>
        <button class="wl-btn wl-btn-secondary" data-a="feed">${t.cta.feed}</button>
      </div>`;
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
          <section class="wl-hero">
            <div class="wl-bot-float" aria-hidden="true"><img class="wl-hero-logo" src="./logo.svg" alt=""/></div>
            <span class="wl-pill"><i aria-hidden="true"></i>${t.hero.pill}</span>
            <h1>${t.hero.title}</h1>
            <p class="wl-sub">${t.hero.subtitle}</p>
            ${cta()}
            <p class="wl-note">${t.hero.note}</p>
            <a class="wl-cue" href="#wl-how" aria-label="${t.cue}">${CHEVRON}</a>
          </section>
        </div>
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
            ${([['map', true], ['secret', false], ['stories', false], ['light', true]] as const).map(([k, wide], i) => {
              const p = t.showcase[k];
              return `<li class="wl-card wl-panel wl-tilt wl-reveal ${wide ? 'wl-panel-wide' : ''}" style="--wl-i:${i + 1}">
                <div><h3>${p.title}</h3><p>${p.text}</p></div>
                <span class="wl-panel-icon" aria-hidden="true">${p.icon}</span>
              </li>`;
            }).join('')}
          </ul>
          <ul class="wl-small">
            ${t.showcase.small.map((s, i) => `<li class="wl-card wl-reveal" style="--wl-i:${5 + i}"><span class="wl-ico" aria-hidden="true">${s.icon}</span><div><h3>${s.title}</h3><p>${s.text}</p></div></li>`).join('')}
          </ul>
        </section>
        <section class="wl-section wl-reveal-root" aria-labelledby="wl-creators">
          <div class="wl-card wl-creators wl-reveal" style="--wl-i:0">
            <div><h3 id="wl-creators">${t.creators.title}</h3><p>${t.creators.text}</p></div>
            <button class="wl-btn wl-btn-primary" data-a="add">${t.cta.add}</button>
          </div>
        </section>
        <section class="wl-final wl-reveal-root" aria-labelledby="wl-final">
          <div class="wl-reveal wl-final-row" style="--wl-i:0">
            <div class="wl-bot-float" aria-hidden="true"><img src="./logo.svg" alt=""/></div>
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

    const io = new IntersectionObserver(es => es.forEach(x => { if (x.isIntersecting) { x.target.classList.add('wl-in'); io.unobserve(x.target); } }), { root, threshold: 0.12 });
    root.querySelectorAll('.wl-reveal-root').forEach(el => io.observe(el));
    const header = root.querySelector('header')!;
    root.addEventListener('scroll', () => header.classList.toggle('wl-scrolled', root.scrollTop > 8), { passive: true });
    root.scrollTop = 0;
  }
  render();
}

export function welcomeSeen() { return localStorage.getItem('vm-welcomed') === '1'; }