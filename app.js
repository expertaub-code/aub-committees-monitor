(function () {
  'use strict';
  var P = window.PORTAL;
  var main = document.getElementById('main');
  if (!P) {
    main.innerHTML = '<div class="empty">Немає даних. Запустіть <b>Оновити зараз.cmd</b> у папці порталу.</div>';
    return;
  }

  var CATS = [
    { id: 'acts', label: 'Нормативні акти НБУ', color: 'var(--c-acts)' },
    { id: 'discussion', label: 'Обговорення проєктів', color: 'var(--c-discussion)' },
    { id: 'law', label: 'Законодавство (ВРУ, КМУ)', color: 'var(--c-law)' },
    { id: 'nbu', label: 'Новини НБУ', color: 'var(--c-nbu)' },
    { id: 'aub', label: 'Новини АУБ', color: 'var(--c-aub)' },
    { id: 'events', label: 'Події та форуми', color: 'var(--c-events)' },
    { id: 'media', label: 'Медіа', color: 'var(--c-media)' }
  ];
  var CATMAP = {};
  CATS.forEach(function (c) { CATMAP[c.id] = c; });

  // ---------- підготовка ----------
  function parseD(s) {
    if (!s) return null;
    var m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(s);
    return m ? new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]) : null;
  }
  var now = new Date();
  P.items.forEach(function (it) {
    it.date = parseD(it.d) || parseD(it.fs);
    it.first = parseD(it.fs);
    it.evDate = it.ev ? parseD(it.ev + 'T00:00') : null;
    it.evEnd = it.ee ? parseD(it.ee + 'T00:00') : null;
    it.rel = {};
    it.r.forEach(function (r) { it.rel[r[0]] = { score: r[1], m: r[2] ? r[2].split('; ') : [] }; });
  });

  // «нове» — з'явилося після попереднього відкриття цієї вкладки
  var LS = 'aubPortal.lastSeen.';
  function lsGet(k) { try { return localStorage.getItem(LS + k); } catch (e) { return null; } }
  function lsSet(k, v) { try { localStorage.setItem(LS + k, v); } catch (e) {} }
  var sessionSeen = {}; // фіксуємо межу «нового» на час сесії, щоб позначки не зникали одразу
  function seenBoundary(key) {
    if (!(key in sessionSeen)) {
      var v = lsGet(key);
      sessionSeen[key] = v ? new Date(+v) : null;
    }
    return sessionSeen[key];
  }
  function isNew(it, key) {
    var b = seenBoundary(key);
    if (!it.first) return false;
    if (!b) return (now - it.first) < 36e5 * 48; // перший візит: нове = за 2 доби
    return it.first > b;
  }
  function markSeen(key) { lsSet(key, String(Date.now())); }

  // ---------- утиліти ----------
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function fmtDate(d) {
    if (!d) return '';
    function p(n) { return (n < 10 ? '0' : '') + n; }
    return p(d.getDate()) + '.' + p(d.getMonth() + 1) + '.' + d.getFullYear();
  }
  function daysAgo(n) { return new Date(now.getTime() - n * 864e5); }
  function toast(msg) {
    var t = document.getElementById('toast');
    t.textContent = msg; t.classList.add('show');
    setTimeout(function () { t.classList.remove('show'); }, 1800);
  }
  function byDateDesc(a, b) { return (b.date || 0) - (a.date || 0); }

  var today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  var MON = ['січ', 'лют', 'бер', 'квіт', 'трав', 'черв', 'лип', 'серп', 'вер', 'жовт', 'лист', 'груд'];
  function isUpcoming(it) {
    if (it.c !== 'events' || !it.up) return false;
    if (it.evDate) return (it.evEnd || it.evDate) >= today;
    return it.date && it.date >= daysAgo(30); // анонс без дати — актуальний місяць
  }
  function byEvent(a, b) {
    if (a.evDate && b.evDate) return a.evDate - b.evDate;
    if (a.evDate) return -1;
    if (b.evDate) return 1;
    return byDateDesc(a, b);
  }
  function upcomingFor(ci) {
    return P.items.filter(function (it) { return isUpcoming(it) && (ci == null || it.rel[ci]); }).sort(byEvent);
  }
  function evHtml(it, ci) {
    var d = it.evDate;
    var badge = d
      ? '<div class="evd"><b>' + d.getDate() + (it.evEnd && +it.evEnd !== +d ? '–' + it.evEnd.getDate() : '') + '</b><span>' + MON[d.getMonth()] + ' ' + d.getFullYear() + '</span></div>'
      : '<div class="evd tbd"><span>дата<br>уточн.</span></div>';
    var names = Object.keys(it.rel).map(function (k) { return P.committees[k].short; });
    var who = it.manual ? (it.p || 'Календар заходів') : (it.s + (it.p ? ' · ' + it.p : ''));
    return '<li class="item ev">' + badge + '<div class="body">' +
      '<div class="meta"><span>' + esc(who) + '</span>' + (it.manual ? '<span class="cat" style="background:var(--accent)">календар АУБ</span>' : '<span>анонс від ' + fmtDate(it.date) + '</span>') + '</div>' +
      (it.u ? '<a class="title" href="' + esc(it.u) + '" target="_blank" rel="noopener">' + esc(it.t) + '</a>' : '<span class="title">' + esc(it.t) + '</span>') +
      (names.length && names.length < P.committees.length ? '<div class="chips">' + names.slice(0, 5).map(function (n) { return '<span class="chip">' + esc(n) + '</span>'; }).join('') + '</div>' : (names.length ? '<div class="chips"><span class="chip">для всіх комітетів</span></div>' : '')) +
      '</div></li>';
  }

  function itemsFor(ci) {
    return P.items.filter(function (it) { return it.rel[ci]; });
  }

  // ---------- шапка ----------
  document.getElementById('portalTitle').textContent = P.title;
  document.title = P.title;
  var g = parseD(P.generated);
  var upd = 'Оновлено: ' + fmtDate(g) + ' ' + (g ? String(g.getHours()).padStart(2, '0') + ':' + String(g.getMinutes()).padStart(2, '0') : '');
  var updEl = document.getElementById('updated');
  updEl.innerHTML = esc(upd) + (P.errors && P.errors.length
    ? '<br><span class="warn" title="' + esc(P.errors.join('\n')) + '">частина джерел недоступна (' + P.errors.length + ')</span>' : '');
  if (g && (now - g) > 864e5) updEl.innerHTML += '<br><span class="warn">дані старші за добу</span>';

  // ---------- навігація ----------
  var nav = document.getElementById('navCommittees');
  function renderNav() {
    nav.innerHTML = P.committees.map(function (c, ci) {
      var list = itemsFor(ci);
      var week = list.filter(function (it) { return it.date && it.date >= daysAgo(7) && it.date <= now && it.c !== 'events'; }).length;
      var nw = list.filter(function (it) { return isNew(it, c.id); }).length;
      return '<a class="nav-item" data-view="' + esc(c.id) + '" href="#' + esc(c.id) + '" title="' + esc(c.name) + '">' +
        '<span>' + esc(c.short) + '</span>' +
        (nw ? '<b class="newb" title="Нових з останнього перегляду">+' + nw + '</b>' : '') +
        '<b class="cnt" title="За 7 днів">' + week + '</b></a>';
    }).join('');
    var ev = upcomingFor(null).length;
    document.getElementById('cnt-events').textContent = ev || '';
  }

  // ---------- рендер елемента ----------
  function itemHtml(it, ci, newKey) {
    var cat = CATMAP[it.c] || CATMAP.media;
    var rel = ci != null ? it.rel[ci] : null;
    var src = !it.p ? it.s : (it.p.indexOf('НБУ') >= 0 || it.p.indexOf('ВРУ') >= 0 ? it.p : it.s + ' · ' + it.p);
    var chips = rel ? rel.m.slice(0, 5).map(function (m) { return '<span class="chip">' + esc(m) + '</span>'; }).join('') : '';
    if (ci == null) {
      var names = Object.keys(it.rel).map(function (k) { return P.committees[k].short; });
      chips = names.slice(0, 4).map(function (n) { return '<span class="chip">' + esc(n) + '</span>'; }).join('');
    }
    return '<li class="item"><div class="bar" style="background:' + cat.color + '"></div><div class="body">' +
      '<div class="meta"><span class="cat" style="background:' + cat.color + '">' + esc(cat.label) + '</span>' +
      '<span>' + fmtDate(it.date) + '</span><span>' + esc(src) + '</span>' +
      (newKey && isNew(it, newKey) ? '<span class="new">нове</span>' : '') +
      (rel ? '<span class="score" title="Бал релевантності за ключовими словами комітету">релевантність ' + rel.score + '</span>' : '') +
      '</div><a class="title" href="' + esc(it.u) + '" target="_blank" rel="noopener">' + esc(it.t) + '</a>' +
      (chips ? '<div class="chips">' + chips + '</div>' : '') + '</div></li>';
  }

  // ---------- стан вкладки комітету ----------
  var state = { cat: 'all', q: '', days: 30, sort: 'date', onlyNew: false };

  function renderCommittee(ci) {
    var c = P.committees[ci];
    var all = itemsFor(ci);
    var since = daysAgo(state.days);
    var q = state.q.trim().toLowerCase();
    var base = all.filter(function (it) {
      if (it.date && it.date < since) return false;
      if (q && it.t.toLowerCase().indexOf(q) < 0) return false;
      if (state.onlyNew && !isNew(it, c.id)) return false;
      return true;
    });
    var counts = { all: base.length };
    CATS.forEach(function (k) { counts[k.id] = 0; });
    base.forEach(function (it) { counts[it.c] = (counts[it.c] || 0) + 1; });
    var list = state.cat === 'all' ? base.filter(function (it) { return it.c !== 'events'; }) : base.filter(function (it) { return it.c === state.cat; });
    if (state.cat === 'events') list = all.filter(function (it) { return it.c === 'events' && (!q || it.t.toLowerCase().indexOf(q) >= 0); });
    if (state.cat === 'events') list.sort(function (a, b) { return (isUpcoming(b) - isUpcoming(a)) || byEvent(a, b); }); else list.sort(state.sort === 'score'
      ? function (a, b) { return (b.rel[ci].score - a.rel[ci].score) || byDateDesc(a, b); }
      : byDateDesc);

    var top = all.filter(function (it) { return it.date && it.date >= daysAgo(7) && it.date <= now && it.c !== 'media' && it.c !== 'events'; })
      .sort(function (a, b) { return (b.rel[ci].score - a.rel[ci].score) || byDateDesc(a, b); }).slice(0, 5);

    var h = '<h1>' + esc(c.name) + '</h1>' +
      '<div class="sub">Комітет створено ' + esc(c.created) + ' · матеріалів за ' + state.days + ' дн.: ' + base.length + '</div>';

    var upc = upcomingFor(ci);
    if (state.cat === 'all' && !q && !state.onlyNew && upc.length) {
      h += '<h2>Найближчі заходи</h2><ul class="list">' + upc.slice(0, 4).map(function (it) { return evHtml(it, ci); }).join('') + '</ul>' +
        (upc.length > 4 ? '<div class="sub"><a href="#" data-cat-go="events">Усі заходи для комітету (' + upc.length + ') →</a></div>' : '');
    }
    if (state.cat === 'all' && !q && !state.onlyNew && top.length) {
      h += '<h2>Головне за тиждень (офіційні джерела)</h2><ul class="list top5">' + top.map(function (it) { return itemHtml(it, ci, c.id); }).join('') + '</ul>';
    }

    h += '<div class="tabs">' +
      '<button class="tab' + (state.cat === 'all' ? ' active' : '') + '" data-cat="all">Усе<b>' + counts.all + '</b></button>' +
      CATS.map(function (k) {
        return '<button class="tab' + (state.cat === k.id ? ' active' : '') + '" data-cat="' + k.id + '">' + esc(k.label) + '<b>' + (counts[k.id] || 0) + '</b></button>';
      }).join('') + '</div>';

    h += '<div class="controls">' +
      '<input type="search" id="q" placeholder="Пошук у заголовках…" value="' + esc(state.q) + '">' +
      '<select id="days">' + [7, 14, 30, P.windowDays].map(function (d) {
        return '<option value="' + d + '"' + (state.days === d ? ' selected' : '') + '>за ' + d + ' днів</option>';
      }).join('') + '</select>' +
      '<select id="sort"><option value="date"' + (state.sort === 'date' ? ' selected' : '') + '>спершу нові</option>' +
      '<option value="score"' + (state.sort === 'score' ? ' selected' : '') + '>за релевантністю</option></select>' +
      '<label><input type="checkbox" id="onlyNew"' + (state.onlyNew ? ' checked' : '') + '> лише нове</label>' +
      '<button class="btn" id="copy" title="Скопіювати список для листа членам комітету">Копіювати дайджест</button>' +
      '</div>';

    h += list.length
      ? '<ul class="list">' + list.map(function (it) { return it.c === 'events' && (isUpcoming(it) || it.manual) ? evHtml(it, ci) : itemHtml(it, ci, c.id); }).join('') + '</ul>'
      : '<div class="empty">За обраними умовами матеріалів немає. Спробуйте збільшити період або вибрати «Усе».</div>';

    h += '<div class="note">Матеріали відібрано автоматично за ключовими словами комітету (файл <code>committees.json</code>). ' +
      'Позначка «нове» — з’явилося після вашого попереднього відкриття цієї вкладки.</div>';
    main.innerHTML = h;

    main.querySelectorAll('[data-cat-go]').forEach(function (a) {
      a.onclick = function (e) { e.preventDefault(); state.cat = a.getAttribute('data-cat-go'); renderCommittee(ci); };
    });
    main.querySelectorAll('.tab').forEach(function (b) {
      b.onclick = function () { state.cat = b.getAttribute('data-cat'); renderCommittee(ci); };
    });
    var qi = document.getElementById('q');
    qi.oninput = function () {
      state.q = qi.value; var pos = qi.selectionStart;
      renderCommittee(ci);
      var n = document.getElementById('q'); n.focus(); n.setSelectionRange(pos, pos);
    };
    document.getElementById('days').onchange = function (e) { state.days = +e.target.value; renderCommittee(ci); };
    document.getElementById('sort').onchange = function (e) { state.sort = e.target.value; renderCommittee(ci); };
    document.getElementById('onlyNew').onchange = function (e) { state.onlyNew = e.target.checked; renderCommittee(ci); };
    document.getElementById('copy').onclick = function () { copyDigest(c, list); };
  }

  function copyDigest(c, list) {
    var lines = [c.name, 'Моніторинг станом на ' + fmtDate(g), ''];
    CATS.forEach(function (k) {
      var part = list.filter(function (it) { return it.c === k.id; });
      if (!part.length) return;
      lines.push(k.label.toUpperCase());
      part.forEach(function (it) { lines.push('• ' + fmtDate(it.date) + ' — ' + it.t + ' (' + it.s + (it.p ? ', ' + it.p : '') + ')\n  ' + it.u); });
      lines.push('');
    });
    var text = lines.join('\n');
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(function () { toast('Дайджест скопійовано (' + list.length + ')'); }, function () { fallbackCopy(text); });
    } else fallbackCopy(text);
  }
  function fallbackCopy(text) {
    var ta = document.createElement('textarea'); ta.value = text; document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); toast('Дайджест скопійовано'); } catch (e) { toast('Не вдалося скопіювати'); }
    document.body.removeChild(ta);
  }

  // ---------- огляд ----------
  function renderOverview() {
    var h = '<h1>Огляд по комітетах</h1><div class="sub">Кількість релевантних матеріалів за 7 днів і нових з вашого останнього перегляду. Натисніть картку, щоб відкрити комітет.</div>';
    h += '<div class="legend">' + CATS.map(function (k) { return '<span><i style="background:' + k.color + '"></i>' + esc(k.label) + '</span>'; }).join('') + '</div>';
    var up = upcomingFor(null);
    h += '<h2>Найближчі форуми та заходи</h2>' + (up.length
      ? '<ul class="list">' + up.slice(0, 5).map(function (it) { return evHtml(it, null); }).join('') + '</ul>' + (up.length > 5 ? '<div class="sub"><a href="#events">Усі заплановані заходи (' + up.length + ') →</a></div>' : '')
      : '<div class="empty">Анонсів заходів поки не знайдено. Додайте відомі заходи у файл events.json.</div>');
    h += '<h2>Комітети</h2><div class="grid">' + P.committees.map(function (c, ci) {
      var list = itemsFor(ci);
      var week = list.filter(function (it) { return it.date && it.date >= daysAgo(7) && it.date <= now && it.c !== 'events'; });
      var nw = list.filter(function (it) { return isNew(it, c.id); }).length;
      var official = week.filter(function (it) { return it.c !== 'media'; }).length;
      var top = week.slice().sort(function (a, b) { return (b.rel[ci].score - a.rel[ci].score) || byDateDesc(a, b); }).slice(0, 3);
      return '<div class="card" data-go="' + esc(c.id) + '"><h3>' + esc(c.name) + '</h3>' +
        '<div class="nums"><span><b>' + week.length + '</b>за тиждень</span><span><b>' + official + '</b>офіційні</span>' +
        '<span class="n"><b>' + nw + '</b>нові</span></div>' +
        (top.length ? '<ul>' + top.map(function (it) { return '<li>' + esc(it.t) + '</li>'; }).join('') + '</ul>' : '<div class="sub">За тиждень нічого релевантного</div>') +
        '</div>';
    }).join('') + '</div>';
    var aub = P.items.filter(function (it) { return it.s === 'АУБ' && it.date >= daysAgo(14); }).sort(byDateDesc).slice(0, 6);
    if (aub.length) h += '<h2>Новини АУБ</h2><ul class="list">' + aub.map(function (it) { return itemHtml(it, null); }).join('') + '</ul>';
    main.innerHTML = h;
    main.querySelectorAll('.card').forEach(function (el) {
      el.onclick = function () { location.hash = el.getAttribute('data-go'); };
    });
  }

  function renderEvents() {
    var up = upcomingFor(null);
    var dated = up.filter(function (it) { return it.evDate; });
    var tbd = up.filter(function (it) { return !it.evDate; });
    var h = '<h1>Форуми та заходи</h1><div class="sub">Заплановані форуми, конференції, круглі столи й засідання для фінансового сектору. Джерела: календар заходів АУБ (файл events.json) та анонси НБУ, ВРУ, АУБ і медіа, у яких знайдено дату або слова «відбудеться», «реєстрація» тощо. Під кожним заходом вказано, яким комітетам він може бути цікавий.</div>';
    h += '<h2>Заплановані (' + dated.length + ')</h2>' + (dated.length ? '<ul class="list">' + dated.map(function (it) { return evHtml(it, null); }).join('') + '</ul>' : '<div class="empty">Заходів з відомою датою поки немає</div>');
    if (tbd.length) h += '<h2>Анонси без точної дати (' + tbd.length + ')</h2><ul class="list">' + tbd.map(function (it) { return evHtml(it, null); }).join('') + '</ul>';
    main.innerHTML = h;
  }
  // ---------- маршрутизація ----------
  var current = null;
  function route() {
    var id = decodeURIComponent(location.hash.replace(/^#/, '')) || 'overview';
    if (current && current !== id) markSeen(current);
    var ci = -1;
    P.committees.forEach(function (c, i) { if (c.id === id) ci = i; });
    if (id !== 'overview' && id !== 'events' && ci < 0) id = 'overview';
    if (id !== current) { state.cat = 'all'; state.q = ''; state.onlyNew = false; }
    current = id;
    if (id === 'overview') renderOverview();
    else if (id === 'events') renderEvents();
    else renderCommittee(ci);
    renderNav();
    document.querySelectorAll('.nav-item').forEach(function (a) {
      a.classList.toggle('active', a.getAttribute('data-view') === id);
    });
    document.getElementById('side').classList.remove('open');
    window.scrollTo(0, 0);
  }
  window.addEventListener('hashchange', route);
  window.addEventListener('beforeunload', function () { if (current && current !== 'overview') markSeen(current); });
  document.getElementById('burger').onclick = function () { document.getElementById('side').classList.toggle('open'); };
  route();
})();
