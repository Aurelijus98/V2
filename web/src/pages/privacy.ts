import './pages.css';
import { privacyCopy, welcomeCopy, pickLang, setLang, type Lang } from './copy';

let lang: Lang = pickLang();
const savedTheme = localStorage.getItem('vm-theme');
let theme: 'light' | 'dark' = savedTheme === 'light' || savedTheme === 'dark' ? savedTheme
  : matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';

const root = document.getElementById('wl-top')!;

function render() {
  const t = privacyCopy[lang], w = welcomeCopy[lang];
  root.dataset.theme = theme;
  root.lang = lang;
  document.title = `${t.title} – VeroMaps`;
  root.innerHTML = `
    <header>
      <div class="wl-bar">
        <a class="wl-brand" href="./"><img src="./logo.svg" alt="" width="30" height="30"/> ${w.brand}</a>
        <div class="wl-tools">
          <div class="wl-legend">
            <button class="wl-lang" data-a="lang" aria-label="${w.footer.language}">${lang.toUpperCase()}</button>
            <i class="wl-legend-rule" aria-hidden="true"></i>
            <button class="wl-daynight" data-a="theme" aria-label="${theme === 'dark' ? w.nav.themeToLight : w.nav.themeToDark}">
              <svg class="wl-icon-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.9 4.9l1.4 1.4m11.4 11.4 1.4 1.4M2 12h2m16 0h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>
              <svg class="wl-icon-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/></svg>
            </button>
          </div>
          <a class="wl-go" href="./">${t.back}</a>
        </div>
      </div>
    </header>
    <main class="wl-doc">
      <div class="wl-doc-hero">
        <span class="wl-doc-eyebrow">VeroMaps</span>
        <h1>${t.title}</h1>
        <p class="wl-doc-updated">${t.updated}</p>
      </div>
      <article class="wl-card">
        ${t.blocks.map(b => b.h ? `<h2>${b.h}</h2>` : `<p>${b.p}</p>`).join('')}
      </article>
    </main>
    <footer>
      <div class="wl-foot">
        <p>${w.footer.copyright}. ${w.footer.rights}</p>
        <div class="wl-foot-links">
          <a href="./">${t.back}</a>
          <button class="wl-lang" data-a="lang" aria-label="${w.footer.language}">${lang.toUpperCase()}</button>
        </div>
      </div>
    </footer>`;
  root.querySelectorAll<HTMLElement>('[data-a]').forEach(el => el.addEventListener('click', () => {
    if (el.dataset.a === 'theme') { theme = theme === 'dark' ? 'light' : 'dark'; localStorage.setItem('vm-theme', theme); render(); }
    else { lang = lang === 'en' ? 'lt' : 'en'; setLang(lang); render(); }
  }));
}
render();
addEventListener('scroll', () => root.querySelector('header')?.classList.toggle('wl-scrolled', scrollY > 8), { passive: true });