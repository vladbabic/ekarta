// eKarta sajt: replika panela (stanja, okretanje kartice, provera PIN-a) i traka menija.
(() => {
  const $ = (id) => document.getElementById(id);
  const panel = $('panel');
  const card = $('card');
  const flip = $('flip');
  const pinrow = $('pinrow');
  const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

  const STATUS = {
    noCard: { title: 'Ubaci ličnu kartu', tries: '3 od 3 pokušaja' },
    ready: { title: 'Kartica je spremna', tries: '3 od 3 pokušaja' },
  };

  let autoplay;
  let testTimer;

  function resetTest() {
    clearTimeout(testTimer);
    pinrow.classList.remove('busy', 'passed');
    $('pinTitle').textContent = 'PIN';
    $('testBtn').textContent = 'Proveri';
  }

  function setFlipped(on) {
    card.classList.toggle('flipped', on);
    flip.setAttribute('aria-pressed', String(on));
  }

  function setState(name) {
    panel.dataset.state = name;
    $('stTitle').textContent = STATUS[name].title;
    $('pinTries').textContent = STATUS[name].tries;
    setFlipped(false);
    resetTest();
  }

  flip.addEventListener('click', () => setFlipped(!card.classList.contains('flipped')));

  // Ekrani na dodir nemaju hover: stakleni tasteri su stalno vidljivi.
  if (matchMedia('(hover: none)').matches) panel.classList.add('touch');

  // „Proveri“ — isti tekstovi kao SelfTestRow.swift.
  $('testBtn').addEventListener('click', () => {
    clearTimeout(autoplay);
    pinrow.classList.remove('passed');
    pinrow.classList.add('busy');
    $('pinTitle').textContent = 'Unesi PIN u prozoru macOS-a';
    $('pinDetail').textContent = 'Pravim probni potpis, istim putem kao browser.';
    testTimer = setTimeout(() => {
      pinrow.classList.remove('busy');
      pinrow.classList.add('passed');
      $('pinTitle').textContent = 'PIN je ispravan';
      $('pinDetail').textContent = 'Na portalu izaberi sertifikat „ПЕТАР ПЕТРОВИЋ 012345678 Auth“.';
      $('testBtn').textContent = 'Ponovo';
    }, 1600);
  });

  // Ikonica u traci menija otvara i zatvara panel.
  const mb = $('mbIcon');
  mb.addEventListener('click', () => {
    const closed = panel.classList.toggle('closed');
    mb.setAttribute('aria-expanded', String(!closed));
  });

  // Svaka poseta dobija karticu iz druge opštine (ilustracije iz Resources/CardArt).
  // Kartica ulazi tek kad je slika učitana, da ne bi bljesnula podrazumevana.
  const front = document.querySelector('.front');
  const artReady = fetch('assets/opstine/opstine.json')
    .then((r) => (r.ok ? r.json() : Promise.reject(new Error(`opstine.json: ${r.status}`))))
    .then((towns) => new Promise((resolve) => {
      const ids = Object.keys(towns);
      const id = ids[Math.floor(Math.random() * ids.length)];
      const img = new Image();
      img.onload = () => {
        front.style.backgroundImage = `linear-gradient(180deg, transparent 40%, rgba(34,56,77,.88)), url("${img.src}")`;
        $('backTown').textContent = towns[id];
        resolve();
      };
      img.onerror = resolve;
      img.src = `assets/opstine/${id}.jpg`;
    }))
    .catch(() => { /* ostaje podrazumevana ilustracija (Beograd) */ });
  const withCap = (p, ms) => Promise.race([p, new Promise((r) => setTimeout(r, ms))]);

  // Jedan orkestrirani trenutak: kartica ulazi u čitač posle učitavanja.
  if (reduceMotion) {
    setState('ready');
  } else {
    setState('noCard');
    autoplay = setTimeout(() => withCap(artReady, 2500).then(() => setState('ready')), 1900);
  }

  // Verzija i veličina najnovijeg izdanja iz appcast-a (functions/api/latest.js);
  // u HTML-u stoji poslednja poznata verzija ako ovo ne uspe.
  fetch('/api/latest')
    .then((r) => (r.ok ? r.json() : Promise.reject(new Error(`api/latest: ${r.status}`))))
    .then(({ version, size, minimumSystemVersion }) => {
      if (typeof version !== 'string' || !/^[\d.]+$/.test(version)) return;
      document.querySelectorAll('[data-version]').forEach((el) => { el.textContent = version; });
      if (Number.isFinite(size)) {
        document.querySelectorAll('[data-size]').forEach((el) => { el.textContent = `${Math.round(size / 1e6)} MB`; });
      }
      const macos = String(minimumSystemVersion ?? '').replace(/\.0$/, '');
      if (/^\d+(\.\d+)?$/.test(macos)) {
        document.querySelectorAll('[data-macos]').forEach((el) => { el.textContent = macos; });
      }
    })
    .catch(() => { /* ostaje verzija iz HTML-a */ });

  // Sat u traci menija, kao na Mac-u: „Čet 10. dec 10:24“.
  const clock = $('clock');
  const fmtDay = new Intl.DateTimeFormat('sr-Latn-RS', { weekday: 'short', day: 'numeric', month: 'short' });
  const fmtTime = new Intl.DateTimeFormat('sr-Latn-RS', { hour: '2-digit', minute: '2-digit' });
  function tick() {
    const now = new Date();
    const day = fmtDay.format(now).replace(/\.$/, '').replace(/^./, (c) => c.toUpperCase());
    clock.textContent = `${day} ${fmtTime.format(now)}`;
    clock.dateTime = now.toISOString();
  }
  tick();
  setInterval(tick, 15000);

  // Traka menija postaje svetla kad se izađe iz hero-a.
  const bar = $('menubar');
  new IntersectionObserver(([e]) => bar.classList.toggle('solid', !e.isIntersecting), { rootMargin: '-34px 0px 0px 0px' })
    .observe(document.querySelector('.hero'));
})();
