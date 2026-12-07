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
        $('[data-live-map]', live).textContent = s.map;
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
}());
