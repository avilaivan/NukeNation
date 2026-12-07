// Nuke Nation — interacciones del cliente (sin dependencias)
(function () {
  const $ = (s, el = document) => el.querySelector(s);
  const $$ = (s, el = document) => [...el.querySelectorAll(s)];

  // ---- Toast ----
  const toastEl = $('[data-toast]');
  let toastT;
  function toast(msg) {
    if (!toastEl) return;
    toastEl.textContent = msg;
    toastEl.classList.add('show');
    clearTimeout(toastT);
    toastT = setTimeout(() => toastEl.classList.remove('show'), 1800);
  }

  // ---- Copiar al portapapeles ----
  document.addEventListener('click', async (e) => {
    const btn = e.target.closest('[data-copy]');
    if (!btn) return;
    const text = btn.getAttribute('data-copy');
    try {
      await navigator.clipboard.writeText(text);
    } catch (_) {
      const ta = document.createElement('textarea');
      ta.value = text; document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove();
    }
    toast(`Copiado: ${text}`);
  });

  // ---- Menú móvil y menú de usuario ----
  const nav = $('[data-nav]');
  const toggle = $('[data-nav-toggle]');
  if (toggle && nav) {
    toggle.addEventListener('click', () => {
      const open = nav.getAttribute('data-open') === 'true';
      nav.setAttribute('data-open', String(!open));
      toggle.setAttribute('aria-expanded', String(!open));
    });
  }
  const menu = $('[data-menu]');
  if (menu) {
    const btn = $('[data-menu-btn]', menu);
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const open = menu.getAttribute('data-open') === 'true';
      menu.setAttribute('data-open', String(!open));
      btn.setAttribute('aria-expanded', String(!open));
    });
    document.addEventListener('click', (e) => { if (!menu.contains(e.target)) menu.setAttribute('data-open', 'false'); });
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape') menu.setAttribute('data-open', 'false'); });
  }

  // ---- Servidor en vivo ----
  const live = $('[data-live]');
  if (live) {
    const fmt = (s) => { const h = Math.floor(s / 3600); const m = Math.floor((s % 3600) / 60); return h ? `${h}h ${m}m` : `${m}m`; };
    const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
    async function refresh() {
      if (document.hidden) return;
      try {
        const s = await fetch('/api/status').then((r) => r.json());
        const mapEl = $('[data-live-map]', live); mapEl.textContent = s.map; mapEl.classList.toggle('long', String(s.map || '').length > 14);
        $('[data-live-players]', live).textContent = s.players;
        $('[data-live-max]', live).textContent = s.maxPlayers;
        $('[data-live-meter]', live).style.width = `${s.maxPlayers ? Math.round((s.players / s.maxPlayers) * 100) : 0}%`;
        const st = $('[data-live-state]', live);
        st.textContent = s.online ? 'En línea' : 'Sin respuesta';
        st.classList.toggle('off', !s.online);
        const list = $('[data-live-list]', live);
        if (list) {
          list.innerHTML = s.list.length
            ? s.list.map((p) => `<li><span>${esc(p.name)}</span><span>${p.score}</span><span>${fmt(p.duration)}</span></li>`).join('')
            : '<li><span class="muted">Nadie conectado ahora mismo</span><span></span><span></span></li>';
        }
      } catch (_) { /* reintenta en el proximo ciclo */ }
    }
    setInterval(refresh, 20000);
  }

  // ---- Resultado de pago: refrescar mientras esté pendiente ----
  const result = $('[data-order-status="pending"]');
  if (result) {
    const id = result.getAttribute('data-order');
    let tries = 0;
    const t = setInterval(async () => {
      tries += 1;
      try {
        const r = await fetch(`/api/orden/${encodeURIComponent(id)}`).then((x) => x.json());
        if (r.status !== 'pending' || tries > 40) { clearInterval(t); location.reload(); }
      } catch (_) { /* ignorar */ }
    }, 4000);
  }

  // ---- Filtro de texturas ----
  $$('[data-tex-filter]').forEach((input) => {
    const grid = input.parentElement.querySelector('.tex-grid');
    input.addEventListener('input', () => {
      const q = input.value.trim().toLowerCase();
      $$('.tex', grid).forEach((t) => { t.hidden = q && !t.dataset.name.includes(q); });
    });
  });
  // Llevar a la vista la textura seleccionada
  $$('.tex-grid').forEach((g) => {
    const sel = $('input:checked', g);
    if (sel) g.scrollTop = sel.closest('.tex').offsetTop - g.offsetTop - 40;
  });

  // ---- Vista previa de colores de chat ----
  const ccc = $('[data-ccc]');
  if (ccc) {
    const get = (n) => $(`[data-pv-in="${n}"]`, ccc);
    const use = (n) => $(`[data-pv-use="${n}"]`, ccc);
    let lastColorField = 'name';
    function paint() {
      const prefix = get('prefix').value.trim();
      const pv = $('[data-pv-prefix]', ccc);
      pv.textContent = prefix;
      pv.style.color = use('prefix_color').checked ? get('prefix_color').value : '#ffb000';
      $('[data-pv-name]', ccc).style.color = use('name').checked ? get('name').value : '#99ccff';
      $('[data-pv-chat]', ccc).style.color = use('chat').checked ? get('chat').value : '#ffffff';
    }
    ccc.addEventListener('input', (e) => {
      const f = e.target.getAttribute('data-pv-in');
      if (f && f !== 'prefix') { lastColorField = f; use(f).checked = true; }
      paint();
    });
    ccc.addEventListener('change', paint);
    $$('[data-preset]', ccc).forEach((b) => b.addEventListener('click', () => {
      get(lastColorField).value = b.getAttribute('data-preset');
      use(lastColorField).checked = true;
      paint();
    }));
    $$('input[type=color]', ccc).forEach((i) => i.addEventListener('focus', () => { lastColorField = i.getAttribute('data-pv-in'); }));
    paint();
  }

  // Ranking: el selector de orden aplica al cambiar
  $$('[data-autosubmit]').forEach((el) => el.addEventListener('change', () => el.form && el.form.submit()));

  const root = document.documentElement;
  const reduced = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;

  // ---- Pantalla de carga: se va al terminar de cargar (mínimo lo que dura el trazo del logo) ----
  const loader = $('[data-loader]');
  if (loader && !root.classList.contains('loader-seen')) {
    const t0 = performance.now();
    const hide = () => setTimeout(() => {
      loader.classList.add('done');
      setTimeout(() => loader.remove(), 600);
    }, Math.max(0, 2100 - (performance.now() - t0)));
    if (document.readyState === 'complete') hide(); else window.addEventListener('load', hide, { once: true });
  } else if (loader) loader.remove();

  // ---- Cursor: punto + anillo con inercia ----
  const mouse = { x: -999, y: -999, active: false };
  if (root.classList.contains('has-cursor')) {
    const dot = $('.cursor-dot'); const ring = $('.cursor-ring');
    let rx = 0; let ry = 0;
    document.addEventListener('mousemove', (e) => {
      mouse.x = e.clientX; mouse.y = e.clientY;
      if (!mouse.active) { mouse.active = true; rx = mouse.x; ry = mouse.y; root.classList.add('cursor-on'); }
      dot.style.transform = `translate3d(${mouse.x}px, ${mouse.y}px, 0)`;
      const t = e.target;
      ring.classList.toggle('hover', !!t.closest('a, button, label, summary, select, [data-copy], [role="button"]'));
      const txt = !!t.closest('input, textarea');
      ring.classList.toggle('text', txt); dot.classList.toggle('text', txt);
    }, { passive: true });
    document.addEventListener('mouseleave', () => { mouse.active = false; root.classList.remove('cursor-on'); });
    document.addEventListener('mousedown', () => ring.classList.add('down'));
    document.addEventListener('mouseup', () => ring.classList.remove('down'));
    (function follow() {
      rx += (mouse.x - rx) * 0.18; ry += (mouse.y - ry) * 0.18;
      ring.style.transform = `translate3d(${rx}px, ${ry}px, 0)`;
      requestAnimationFrame(follow);
    }());
  } else {
    document.addEventListener('pointermove', (e) => { mouse.x = e.clientX; mouse.y = e.clientY; mouse.active = true; }, { passive: true });
  }

  // ---- Fondo: "campo de decaimiento" ----
  // Matriz de dosímetro (puntos) que reacciona a nubes de contaminación que derivan,
  // a eventos de decaimiento (onda que recorre la matriz) y a trazas de partículas
  // tipo cámara de burbujas (espirales alfa/beta). El cursor actúa como fuente.
  (function decayField() {
    const cv = document.createElement('canvas');
    cv.className = 'bg-field'; cv.setAttribute('aria-hidden', 'true');
    document.body.prepend(cv);
    const ctx = cv.getContext('2d');
    const GAP = 26;
    let W = 0; let H = 0; let dpr = 1; let cols = 0; let rows = 0;
    const waves = []; const tracks = [];

    function size() {
      dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      W = innerWidth; H = innerHeight;
      cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      cols = Math.ceil(W / GAP) + 1; rows = Math.ceil(H / GAP) + 2;
    }
    size();
    addEventListener('resize', size);

    // ruido suave barato (suma de senos) para las nubes que derivan
    const cloud = (x, y, t) => {
      const a = Math.sin(x * 0.0042 + t * 0.00011) + Math.sin(y * 0.0051 - t * 0.00009);
      const b = Math.sin((x + y) * 0.0027 + t * 0.00007) + Math.sin((x - y) * 0.0033 - t * 0.00013);
      return (a + b) * 0.25; // -1..1
    };

    function spawnDecay(x, y) {
      waves.push({ x, y, r: 0, life: 1 });
      const n = 2 + Math.floor(Math.random() * 3);
      for (let i = 0; i < n; i++) {
        const ang = Math.random() * Math.PI * 2;
        const alpha = Math.random() < 0.35; // alfa: traza corta y gruesa; beta: larga y en espiral
        tracks.push({
          pts: [[x, y]], x, y, ang,
          v: alpha ? 3.2 : 4.4, curl: (alpha ? 0.004 : 0.02) * (Math.random() < 0.5 ? -1 : 1),
          grow: alpha ? 1.0 : 1.045, len: alpha ? 26 : 70 + Math.random() * 60,
          w: alpha ? 1.8 : 1, life: 1, gold: Math.random() < 0.12,
        });
      }
    }

    let last = 0; let nextDecay = 600;
    function frame(now) {
      requestAnimationFrame(frame);
      if (document.hidden || now - last < 33) return; // ~30 fps
      const dt = Math.min(now - last, 80); last = now;
      ctx.clearRect(0, 0, W, H);

      nextDecay -= dt;
      if (nextDecay <= 0) {
        spawnDecay(Math.random() * W, Math.random() * H);
        nextDecay = 900 + Math.random() * 1500;
      }

      // matriz: el desplazamiento por scroll le da paralaje
      const sy = (scrollY * 0.35) % GAP;
      for (let j = 0; j < rows; j++) {
        const y = j * GAP - sy;
        for (let i = 0; i < cols; i++) {
          const x = i * GAP + (j % 2 ? GAP / 2 : 0);
          let e = Math.max(0, cloud(x, y + scrollY * 0.35, now) - 0.1) * 0.75;
          for (const w of waves) {
            const d = Math.hypot(x - w.x, y - w.y);
            const k = 1 - Math.abs(d - w.r) / 34;
            if (k > 0) e += k * w.life * 0.9;
          }
          if (mouse.active) {
            const d = Math.hypot(x - mouse.x, y - mouse.y);
            if (d < 180) e += (1 - d / 180) * 0.8;
          }
          if (e > 1) e = 1;
          const a = 0.1 + e * 0.8;
          const r = 1.1 + e * 1.8;
          ctx.fillStyle = e > 0.05 ? `rgba(67,226,255,${a.toFixed(3)})` : 'rgba(140,175,210,0.11)';
          ctx.fillRect(x - r / 2, y - r / 2, r, r);
        }
      }

      // ondas de decaimiento
      for (let k = waves.length - 1; k >= 0; k--) {
        const w = waves[k];
        w.r += dt * 0.16; w.life -= dt / 2200;
        if (w.life <= 0) { waves.splice(k, 1); continue; }
        ctx.beginPath(); ctx.arc(w.x, w.y, w.r, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(67,226,255,${(w.life * 0.22).toFixed(3)})`; ctx.lineWidth = 1; ctx.stroke();
      }

      // trazas de partículas
      ctx.lineCap = 'round';
      for (let k = tracks.length - 1; k >= 0; k--) {
        const p = tracks[k];
        if (p.pts.length < p.len) {
          p.ang += p.curl; p.curl *= p.grow; p.v *= 0.985;
          p.x += Math.cos(p.ang) * p.v; p.y += Math.sin(p.ang) * p.v;
          p.pts.push([p.x, p.y]);
        } else p.life -= dt / 1600;
        if (p.life <= 0) { tracks.splice(k, 1); continue; }
        ctx.beginPath();
        p.pts.forEach(([x, y], i) => (i ? ctx.lineTo(x, y) : ctx.moveTo(x, y)));
        ctx.strokeStyle = p.gold ? `rgba(240,205,110,${(p.life * 0.75).toFixed(3)})` : `rgba(160,236,255,${(p.life * 0.65).toFixed(3)})`;
        ctx.lineWidth = p.w; ctx.stroke();
        // burbujas a lo largo de la traza
        for (let i = 0; i < p.pts.length; i += 6) {
          const [x, y] = p.pts[i];
          ctx.fillStyle = `rgba(200,245,255,${(p.life * 0.35).toFixed(3)})`;
          ctx.fillRect(x - 1, y - 1, 2, 2);
        }
      }
    }

    // clic: el usuario dispara un decaimiento donde hace clic (solo en zonas vacías)
    document.addEventListener('click', (e) => {
      if (e.target.closest('a, button, input, select, textarea, label, summary, .panel, .table-wrap, .live')) return;
      spawnDecay(e.clientX, e.clientY);
    });

    if (reduced) {
      // sin animación: un único cuadro estático
      last = -1000; frame(0);
      return;
    }
    spawnDecay(W * 0.72, H * 0.28);
    requestAnimationFrame(frame);
  }());

  // ---- Aparición al hacer scroll ----
  if (!reduced && 'IntersectionObserver' in window) {
    const els = $$('.section-head, .news-card, .podium-top, .vip-band, .discord-card, .staff-group, .benefit, .faq details');
    const io = new IntersectionObserver((entries) => entries.forEach((en) => {
      if (en.isIntersecting) { en.target.classList.add('in'); io.unobserve(en.target); }
    }), { rootMargin: '0px 0px -8% 0px' });
    els.forEach((el) => { if (el.getBoundingClientRect().top > innerHeight) { el.classList.add('reveal'); io.observe(el); } });
  }

  // ---- Contadores del hero ----
  $$('[data-count]').forEach((el) => {
    const end = Number(el.getAttribute('data-count')) || 0;
    if (reduced || !end) return;
    const delay = root.classList.contains('loader-seen') ? 200 : 2300;
    const fmtN = (n) => n.toLocaleString('es-AR');
    el.textContent = '0';
    setTimeout(() => {
      const t0 = performance.now();
      (function step(t) {
        const k = Math.min(1, (t - t0) / 1400);
        el.textContent = fmtN(Math.round(end * (1 - Math.pow(1 - k, 3))));
        if (k < 1) requestAnimationFrame(step);
      }(t0));
    }, delay);
  });
}());
