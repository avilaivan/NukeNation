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
        const s = await fetch('/api/status', { cache: 'no-store' }).then((r) => r.json());
        const mapEl = $('[data-live-map]', live); mapEl.textContent = s.map; mapEl.classList.toggle('long', String(s.map || '').length > 14);
        $('[data-live-players]', live).textContent = s.players;
        $('[data-live-max]', live).textContent = s.maxPlayers;
        $('[data-live-meter]', live).style.width = `${s.maxPlayers ? Math.round((s.players / s.maxPlayers) * 100) : 0}%`;
        const st = $('[data-live-state]', live);
        st.textContent = s.online ? 'En línea' : 'Sin respuesta';
        st.classList.toggle('off', !s.online);
        const list = $('[data-live-list]', live);
        if (list) {
          const empty = s.players > 0 ? `${s.players} jugando ahora (actualizando la lista…)` : 'Nadie conectado ahora mismo';
          list.innerHTML = s.list.length
            ? s.list.map((p) => `<li><span>${esc(p.name)}</span><span>${p.score}</span><span>${fmt(p.duration)}</span></li>`).join('')
            : `<li><span class="muted">${empty}</span><span></span><span></span></li>`;
        }
      } catch (_) { /* reintenta en el proximo ciclo */ }
    }
    // Tiempo real: cada 10 s, al volver a la pestaña y apenas carga (por si la página vino de caché)
    setInterval(refresh, 10000);
    document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); });
    window.addEventListener('pageshow', refresh);
    setTimeout(refresh, 1500);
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

  // ---- Fondo: "campo de tiro" ----
  // Matriz de puntos (reacciona a nubes que derivan y al cursor) + escenas de disparo:
  // una mira estilo CS se fija en un punto, dispara una ráfaga con trazadoras rectas
  // y el retroceso dibuja el patrón de spray; cada impacto deja chispas y un agujero de bala.
  (function shootingRange() {
    const cv = document.createElement('canvas');
    cv.className = 'bg-field'; cv.setAttribute('aria-hidden', 'true');
    document.body.prepend(cv);
    const ctx = cv.getContext('2d');
    const GAP = 26;
    let W = 0; let H = 0; let dpr = 1; let cols = 0; let rows = 0;
    const flashes = []; const tracers = []; const sparks = []; const holes = []; const reticles = [];

    function size() {
      dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      W = innerWidth; H = innerHeight;
      cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      cols = Math.ceil(W / GAP) + 1; rows = Math.ceil(H / GAP) + 2;
    }
    size();
    addEventListener('resize', size);

    const cloud = (x, y, t) => {
      const a = Math.sin(x * 0.0042 + t * 0.00011) + Math.sin(y * 0.0051 - t * 0.00009);
      const b = Math.sin((x + y) * 0.0027 + t * 0.00007) + Math.sin((x - y) * 0.0033 - t * 0.00013);
      return (a + b) * 0.25;
    };
    const rnd = (a, b) => a + Math.random() * (b - a);

    // origen fuera de pantalla, del lado más lejano al objetivo
    function edgeOrigin(tx, ty) {
      const side = tx < W / 2 ? 1 : 0;
      return { x: side ? W + 40 : -40, y: Math.min(H + 40, Math.max(-40, ty + rnd(-H * 0.35, H * 0.35))) };
    }

    function shoot(ox, oy, tx, ty, gold) {
      const d = Math.hypot(tx - ox, ty - oy);
      tracers.push({ ox, oy, tx, ty, d, t: 0, gold });
    }

    function impact(x, y, gold) {
      holes.push({ x, y, life: 1, rot: Math.random() * Math.PI, cracks: 3 + Math.floor(Math.random() * 3) });
      flashes.push({ x, y, r: 0, life: 1 });
      const n = 6 + Math.floor(Math.random() * 5);
      for (let i = 0; i < n; i++) {
        const ang = rnd(0, Math.PI * 2); const v = rnd(0.12, 0.38);
        sparks.push({ x, y, vx: Math.cos(ang) * v, vy: Math.sin(ang) * v - 0.08, life: 1, gold });
      }
    }

    // ráfaga: mira -> espera -> disparos que suben y se abren (patrón de spray)
    function burst(tx, ty) {
      const o = edgeOrigin(tx, ty);
      const shots = 3 + Math.floor(Math.random() * 5);
      const gold = Math.random() < 0.15;
      const ret = { x: tx, y: ty, life: 0, kick: 0, hold: 420 + shots * 95, age: 0 };
      reticles.push(ret);
      let sx = tx; let sy = ty; let drift = Math.random() < 0.5 ? -1 : 1;
      for (let i = 0; i < shots; i++) {
        const px = sx; const py = sy;
        setTimeout(() => { shoot(o.x, o.y, px, py, gold); ret.kick = 1; }, 380 + i * 95);
        sy -= rnd(7, 14) * (i < 4 ? 1 : 0.4);      // sube con el retroceso
        if (i > 2) sx += drift * rnd(6, 13);       // después se va de costado
        if (i === 5) drift = -drift;
      }
    }

    let last = 0; let nextBurst = 700;
    function frame(now) {
      requestAnimationFrame(frame);
      if (document.hidden || now - last < 33) return;
      const dt = Math.min(now - last, 80); last = now;
      ctx.clearRect(0, 0, W, H);

      nextBurst -= dt;
      if (nextBurst <= 0) {
        burst(rnd(W * 0.08, W * 0.92), rnd(H * 0.15, H * 0.85));
        nextBurst = rnd(1800, 3400);
      }

      // matriz de puntos
      const sy = (scrollY * 0.35) % GAP;
      for (let j = 0; j < rows; j++) {
        const y = j * GAP - sy;
        for (let i = 0; i < cols; i++) {
          const x = i * GAP + (j % 2 ? GAP / 2 : 0);
          let e = Math.max(0, cloud(x, y + scrollY * 0.35, now) - 0.1) * 0.75;
          for (const f of flashes) {
            const d = Math.hypot(x - f.x, y - f.y);
            const k = 1 - Math.abs(d - f.r) / 22;
            if (k > 0) e += k * f.life;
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

      // onda de impacto sobre la matriz (corta)
      for (let k = flashes.length - 1; k >= 0; k--) {
        const f = flashes[k];
        f.r += dt * 0.22; f.life -= dt / 520;
        if (f.life <= 0) flashes.splice(k, 1);
      }

      // agujeros de bala
      for (let k = holes.length - 1; k >= 0; k--) {
        const h = holes[k];
        h.life -= dt / 4200;
        if (h.life <= 0) { holes.splice(k, 1); continue; }
        const a = Math.min(1, h.life * 1.6);
        ctx.save(); ctx.translate(h.x, h.y); ctx.rotate(h.rot);
        ctx.strokeStyle = `rgba(160,236,255,${(a * 0.35).toFixed(3)})`; ctx.lineWidth = 1;
        ctx.beginPath();
        for (let i = 0; i < h.cracks; i++) {
          const ang = (i / h.cracks) * Math.PI * 2 + i;
          ctx.moveTo(Math.cos(ang) * 4, Math.sin(ang) * 4);
          ctx.lineTo(Math.cos(ang) * (9 + (i % 2) * 5), Math.sin(ang) * (9 + (i % 2) * 5));
        }
        ctx.stroke();
        ctx.beginPath(); ctx.arc(0, 0, 3.2, 0, Math.PI * 2);
        ctx.fillStyle = 'rgba(2,5,10,0.9)'; ctx.fill();
        ctx.strokeStyle = `rgba(67,226,255,${(a * 0.7).toFixed(3)})`; ctx.stroke();
        ctx.restore();
      }

      // trazadoras: segmento brillante que viaja en línea recta
      ctx.lineCap = 'round';
      for (let k = tracers.length - 1; k >= 0; k--) {
        const t = tracers[k];
        t.t += dt * 2.6;
        const head = Math.min(t.t, t.d); const tail = Math.max(0, t.t - 170);
        if (tail >= t.d) { tracers.splice(k, 1); continue; }
        const ux = (t.tx - t.ox) / t.d; const uy = (t.ty - t.oy) / t.d;
        const hx = t.ox + ux * head; const hy = t.oy + uy * head;
        const lx = t.ox + ux * tail; const ly = t.oy + uy * tail;
        const g = ctx.createLinearGradient(lx, ly, hx, hy);
        g.addColorStop(0, 'rgba(67,226,255,0)');
        g.addColorStop(1, t.gold ? 'rgba(255,226,150,0.95)' : 'rgba(210,248,255,0.95)');
        ctx.strokeStyle = g; ctx.lineWidth = 1.6;
        ctx.beginPath(); ctx.moveTo(lx, ly); ctx.lineTo(hx, hy); ctx.stroke();
        if (!t.hit && t.t >= t.d) { t.hit = true; impact(t.tx, t.ty, t.gold); }
      }

      // chispas
      for (let k = sparks.length - 1; k >= 0; k--) {
        const s = sparks[k];
        s.vy += dt * 0.0006; s.x += s.vx * dt; s.y += s.vy * dt; s.life -= dt / 420;
        if (s.life <= 0) { sparks.splice(k, 1); continue; }
        ctx.strokeStyle = s.gold ? `rgba(255,214,120,${s.life.toFixed(3)})` : `rgba(180,242,255,${s.life.toFixed(3)})`;
        ctx.lineWidth = 1.2;
        ctx.beginPath(); ctx.moveTo(s.x, s.y); ctx.lineTo(s.x - s.vx * 18, s.y - s.vy * 18); ctx.stroke();
      }

      // mira estilo CS: 4 líneas con hueco + punto; el hueco se abre con cada disparo
      for (let k = reticles.length - 1; k >= 0; k--) {
        const r = reticles[k];
        r.age += dt;
        r.life = r.age < 180 ? r.age / 180 : r.age > r.hold ? Math.max(0, 1 - (r.age - r.hold) / 300) : 1;
        if (r.age > r.hold + 300) { reticles.splice(k, 1); continue; }
        r.kick = Math.max(0, r.kick - dt / 140);
        const lock = r.age < 380 ? 1 - r.age / 380 : 0; // se cierra al fijar el objetivo
        const gap = 5 + lock * 14 + r.kick * 7; const len = 9;
        ctx.strokeStyle = `rgba(76,242,160,${(r.life * 0.9).toFixed(3)})`; ctx.lineWidth = 1.6;
        ctx.beginPath();
        ctx.moveTo(r.x - gap - len, r.y); ctx.lineTo(r.x - gap, r.y);
        ctx.moveTo(r.x + gap, r.y); ctx.lineTo(r.x + gap + len, r.y);
        ctx.moveTo(r.x, r.y - gap - len); ctx.lineTo(r.x, r.y - gap);
        ctx.moveTo(r.x, r.y + gap); ctx.lineTo(r.x, r.y + gap + len);
        ctx.stroke();
        ctx.fillStyle = `rgba(76,242,160,${(r.life * 0.9).toFixed(3)})`;
        ctx.fillRect(r.x - 1, r.y - 1, 2, 2);
      }
    }

    // clic en zona vacía: disparo al punto
    document.addEventListener('click', (e) => {
      if (e.target.closest('a, button, input, select, textarea, label, summary, .panel, .table-wrap, .live')) return;
      const o = edgeOrigin(e.clientX, e.clientY);
      shoot(o.x, o.y, e.clientX, e.clientY, false);
    });

    if (reduced) { last = -1000; frame(0); return; }
    burst(W * 0.7, H * 0.35);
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

  // ---- Firma DKZ del footer ----
  // Safari (Mac/iPhone) no muestra la transparencia de los WebM: ahí se usa el WebP animado.
  $$('[data-dkz] video').forEach((video) => {
    const ua = navigator.userAgent;
    const isSafari = /Safari/.test(ua) && !/Chrome|Chromium|CriOS|Edg|FxiOS|Android/.test(ua);
    if (isSafari || !video.canPlayType('video/webm; codecs="vp09.00.10.08"')) {
      const img = document.createElement('img');
      img.src = '/img/brand/dkz-sign.webp';
      img.alt = '';
      img.className = 'footer-credit-video';
      img.loading = 'lazy';
      video.replaceWith(img);
      return;
    }
    video.muted = true;
    video.play().catch(() => {});
  });
}());

// Top armas: buscador y filtro por tipo de arma, y buscador de jugadores en la página de cada arma
(function () {
  const norm = (s) => String(s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[\s\-_.]+/g, '');
  const tools = document.querySelector('[data-armory]');
  if (tools) {
    const q = tools.querySelector('[data-armory-q]');
    const cards = [...document.querySelectorAll('[data-armory-grid] .wcard')];
    const empty = document.querySelector('[data-armory-empty]');
    const btns = [...tools.querySelectorAll('[data-cat]')];
    let cat = '';
    const apply = () => {
      const t = norm(q.value);
      let shown = 0;
      for (const c of cards) {
        const ok = (!cat || c.dataset.cat === cat) && (!t || norm(c.dataset.search).includes(t));
        c.hidden = !ok;
        if (ok) shown++;
      }
      if (empty) empty.hidden = shown > 0;
    };
    q.addEventListener('input', apply);
    btns.forEach((b) => b.addEventListener('click', () => {
      cat = b.dataset.cat;
      btns.forEach((x) => (x === b ? x.setAttribute('aria-current', 'true') : x.removeAttribute('aria-current')));
      apply();
    }));
  }
  document.querySelectorAll('[data-list-q]').forEach((input) => {
    const body = document.querySelector(input.dataset.listQ);
    const empty = document.querySelector('[data-list-empty]');
    if (!body) return;
    const rows = [...body.rows];
    input.addEventListener('input', () => {
      const t = norm(input.value);
      let shown = 0;
      for (const r of rows) { const ok = !t || norm(r.dataset.search).includes(t); r.hidden = !ok; if (ok) shown++; }
      if (empty) empty.hidden = shown > 0;
    });
  });
  // La ficha del arma activa queda visible en la tira de armas
  const cur = document.querySelector('.wchips [aria-current="page"]');
  if (cur) cur.scrollIntoView({ block: 'nearest', inline: 'center' });
})();

// Formularios que piden confirmación antes de enviarse (data-confirm="mensaje")
document.addEventListener('submit', (e) => {
  const msg = e.target instanceof HTMLFormElement && e.target.dataset.confirm;
  if (msg && !window.confirm(msg)) e.preventDefault();
});
