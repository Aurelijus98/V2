// Žvaigždėtas fonas: piešiamas vieną kartą (ir keičiant dydį)
export function initStars(c: HTMLCanvasElement) {
  const draw = () => {
    const dpr = Math.min(devicePixelRatio, 2), w = (c.width = innerWidth * dpr), h = (c.height = innerHeight * dpr);
    const g = c.getContext('2d')!;
    let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
    const bg = g.createRadialGradient(w / 2, h / 2, 0, w / 2, h / 2, Math.max(w, h) * 0.75);
    bg.addColorStop(0, '#0b1430'); bg.addColorStop(0.6, '#040814'); bg.addColorStop(1, '#000');
    g.fillStyle = bg; g.fillRect(0, 0, w, h);
    g.save(); g.translate(w / 2, h / 2); g.rotate(-0.5);
    const band = g.createLinearGradient(0, -h * 0.25, 0, h * 0.25);
    band.addColorStop(0, 'rgba(120,130,200,0)'); band.addColorStop(0.5, 'rgba(140,150,220,0.07)'); band.addColorStop(1, 'rgba(120,130,200,0)');
    g.fillStyle = band; g.fillRect(-w, -h * 0.25, w * 2, h * 0.5);
    for (let i = 0; i < 9000; i++) {
      g.fillStyle = `rgba(220,225,255,${rnd() * 0.35})`;
      g.fillRect((rnd() - 0.5) * w * 1.8, (rnd() + rnd() + rnd() + rnd() - 2) * h * 0.09, dpr * 0.8, dpr * 0.8);
    }
    g.restore();
    for (let i = 0; i < (w * h) / 2200; i++) {
      g.fillStyle = `rgba(${['255,255,255', '200,215,255', '255,230,200'][i % 3]},${0.4 + rnd() * 0.6})`;
      g.beginPath(); g.arc(rnd() * w, rnd() * h, rnd() ** 6 * 1.6 * dpr + 0.3, 0, 7); g.fill();
    }
  };
  draw();
  let to: number | undefined;
  addEventListener('resize', () => { clearTimeout(to); to = window.setTimeout(draw, 200); });
}
