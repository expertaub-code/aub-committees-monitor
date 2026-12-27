(function () {
  'use strict';
  var P = window.PORTAL;
  var main = document.getElementById('main');
  if (!P) {
    main.innerHTML = '<div class="empty">Немає даних. Запустіть <b>Оновити зараз.cmd</b> у папці порталу.</div>';
    return;
  }

  var CATS = {
    acts: { label: 'Акт НБУ', color: 'var(--c-acts)' },
    discussion: { label: 'Обговорення', color: 'var(--c-discussion)' },
    law: { label: 'Законодавство', color: 'var(--c-law)' },
    court: { label: 'Судова практика', color: 'var(--c-court)' },
    nbu: { label: 'Регулятор', color: 'var(--c-nbu)' },
    aub: { label: 'АУБ', color: 'var(--c-aub)' },
    media: { label: 'Ринок', color: 'var(--c-media)' }
  };

  // ---------- утиліти ----------
  function parseD(s) {
    var m = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/.exec(s || '');
    return m ? new Date(+m[1], +m[2] - 1, +m[3], +(m[4] || 0), +(m[5] || 0)) : null;
  }
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function p2(n) { return (n < 10 ? '0' : '') + n; }
  function fmtDate(d) { return d ? p2(d.getDate()) + '.' + p2(d.getMonth() + 1) + '.' + d.getFullYear() : ''; }
  function plural(n, one, few, many) {
    var a = n % 10, b = n % 100;
    return n + ' ' + (a === 1 && b !== 11 ? one : a >= 2 && a <= 4 && (b < 12 || b > 14) ? few : many);
  }
  var now = new Date();
  var today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  function daysAgo(n) { return new Date(today.getTime() - n * 864e5); }
  var toastTimer;
  function toast(msg) {
    var t = document.getElementById('toast');
    t.textContent = msg; t.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { t.classList.remove('show'); }, 2000);
  }
  function copyText(text, msg) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(function () { toast(msg); }, function () { fallbackCopy(text, msg); });
    } else fallbackCopy(text, msg);
  }
  function fallbackCopy(text, msg) {
    var ta = document.createElement('textarea');
    ta.value = text; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    var ok = false;
    try { ok = document.execCommand('copy'); } catch (e) {}
    document.body.removeChild(ta);
    toast(ok ? msg : 'Не вдалося скопіювати');
  }

  // ---------- дані ----------
  P.items.forEach(function (it, i) {
    it.i = i;
    it.date = parseD(it.d);
    it.first = parseD(it.fs) || it.date;
    it.src = it.s === 'Медіа' ? it.p : (it.s === 'АУБ' ? 'АУБ' : /НБУ|ВРУ/.test(it.p) ? it.p : it.s + (it.p && it.p !== it.s ? ', ' + it.p : ''));
    it.rel = {};
    it.r.forEach(function (r) { it.rel[r[0]] = r[1]; });
  });
  (P.events || []).forEach(function (e) { e.from = parseD(e.d); e.to = parseD(e.e) || e.from; });

  function itemsFor(ci, days) {
    var since = daysAgo(days);
    return P.items.filter(function (it) { return (it.rel[ci] != null) && it.date >= since; })
      .sort(function (a, b) { return b.date - a.date; });
  }
  function eventsFor(ci) {
    return (P.events || []).filter(function (e) { return e.to >= today && (ci == null || e.r.indexOf(ci) >= 0); })
      .sort(function (a, b) { return a.from - b.from; });
  }

  // «нове» — з'явилося після попереднього відкриття вкладки
  var LS = 'aubPortal.lastSeen.', seen = {};
  function isNew(it, key) {
    if (!(key in seen)) {
      var v = null;
      try { v = localStorage.getItem(LS + key); } catch (e) {}
      seen[key] = v ? +v : 0;
    }
    return seen[key] ? +it.first > seen[key] : (now - it.first) < 36e5 * 48;
  }
  function markSeen(key) { try { localStorage.setItem(LS + key, String(Date.now())); } catch (e) {} }

  // ---------- тексти для чату ----------
  function chatItem(it) { return it.t + '\n' + it.src + ', ' + fmtDate(it.date) + '\n' + it.u; }
  function chatDigest(c, list) {
    return 'Новини для комітету «' + c.short + '»\n\n' + list.map(function (it, i) {
      return (i + 1) + '. ' + chatItem(it);
    }).join('\n\n');
  }

  // ---------- шапка ----------
  document.getElementById('portalTitle').textContent = P.title;
  document.title = P.title;
  var g = parseD(P.generated);
  var updEl = document.getElementById('updated');
  updEl.innerHTML = 'Оновлено: ' + fmtDate(g) + (g ? ' ' + p2(g.getHours()) + ':' + p2(g.getMinutes()) : '') +
    (P.errors && P.errors.length ? '<br><span class="warn" title="' + esc(P.errors.join('\n')) + '">частина джерел недоступна</span>' : '') +
    (g && now - g > 864e5 ? '<br><span class="warn">дані старші за добу</span>' : '');

  // ---------- розмітка ----------
  function itemHtml(it, key) {
    var cat = CATS[it.c] || CATS.media;
    return '<li class="item"><div class="bar" style="background:' + cat.color + '"></div><div class="body">' +
      '<div class="meta"><span class="cat" style="background:' + cat.color + '">' + esc(cat.label) + '</span>' +
      '<span>' + fmtDate(it.date) + '</span><span>' + esc(it.src) + '</span>' +
      (isNew(it, key) ? '<span class="new">нове</span>' : '') + '</div>' +
      '<a class="title" href="' + esc(it.u) + '" target="_blank" rel="noopener">' + esc(it.t) + '</a></div>' +
      '<button class="btn small" data-copy="' + it.i + '" title="Скопіювати заголовок, джерело й посилання">Копіювати</button></li>';
  }
  var MON = ['січ', 'лют', 'бер', 'квіт', 'трав', 'черв', 'лип', 'серп', 'вер', 'жовт', 'лист', 'груд'];
  function eventsHtml(list) {
    if (!list.length) return '';
    return '<h2>Найближчі заходи</h2><ul class="list">' + list.map(function (e) {
      return '<li class="item ev"><div class="evd"><b>' + e.from.getDate() + '</b><span>' + MON[e.from.getMonth()] + ' ' + e.from.getFullYear() + '</span></div>' +
        '<div class="body"><div class="meta"><span>' + esc(e.p) + '</span></div>' +
        (e.u ? '<a class="title" href="' + esc(e.u) + '" target="_blank" rel="noopener">' + esc(e.t) + '</a>' : '<span class="title">' + esc(e.t) + '</span>') +
        '</div></li>';
    }).join('') + '</ul>';
  }

  var nav = document.getElementById('navCommittees');
  function renderNav() {
    nav.innerHTML = P.committees.map(function (c, ci) {
      var nw = itemsFor(ci, P.windowDays).filter(function (it) { return isNew(it, c.id); }).length;
      return '<a class="nav-item" data-view="' + esc(c.id) + '" href="#' + esc(c.id) + '" title="' + esc(c.name) + '">' +
        '<span>' + esc(c.short) + '</span>' +
        (nw ? '<b class="newb" title="Нових з останнього перегляду">+' + nw + '</b>' : '') + '</a>';
    }).join('');
  }

  // ---------- вкладка комітету ----------
  var PERIODS = [[7, 'Тиждень'], [14, '2 тижні'], [P.windowDays, '3 тижні']];
  var days = 14;
  function renderCommittee(ci) {
    var c = P.committees[ci];
    var list = itemsFor(ci, days);
    main.innerHTML = '<h1>' + esc(c.name) + '</h1>' +
      '<div class="sub"><a href="' + esc(c.url) + '" target="_blank" rel="noopener">Сторінка комітету на сайті АУБ</a></div>' +
      '<div class="controls"><div class="seg" role="group" aria-label="Період">' + PERIODS.map(function (p) {
        return '<button data-days="' + p[0] + '" aria-pressed="' + (p[0] === days) + '">' + p[1] + '</button>';
      }).join('') + '</div>' +
      (list.length ? '<button class="btn primary" id="copyAll">Копіювати добірку для чату (' + list.length + ')</button>' : '') + '</div>' +
      eventsHtml(eventsFor(ci)) +
      (list.length ? '<ul class="list">' + list.map(function (it) { return itemHtml(it, c.id); }).join('') + '</ul>'
        : '<div class="empty">За цей період важливих новин для комітету не знайдено.' + (days < P.windowDays ? ' Спробуйте довший період.' : '') + '</div>') +
      '<div class="note">Новини відібрано автоматично за темами комітету. Перед надсиланням у чат перегляньте добірку.</div>';

    main.querySelectorAll('[data-days]').forEach(function (b) {
      b.onclick = function () { days = +b.getAttribute('data-days'); renderCommittee(ci); };
    });
    main.querySelectorAll('[data-copy]').forEach(function (b) {
      b.onclick = function () { copyText(chatItem(P.items[+b.getAttribute('data-copy')]), 'Новину скопійовано'); };
    });
    var all = document.getElementById('copyAll');
    if (all) all.onclick = function () { copyText(chatDigest(c, list), 'Скопійовано ' + plural(list.length, 'новину', 'новини', 'новин')); };
  }

  // ---------- огляд ----------
  function renderOverview() {
    main.innerHTML = '<h1>Новини за два тижні</h1>' +
      '<div class="sub">Коротка добірка для кожного комітету. Відкрийте комітет, щоб скопіювати новини в чат.</div>' +
      eventsHtml(eventsFor(null)) +
      '<div class="grid">' + P.committees.map(function (c, ci) {
        var list = itemsFor(ci, 14);
        var top = list.slice().sort(function (a, b) { return (b.rel[ci] - a.rel[ci]) || (b.date - a.date); }).slice(0, 3);
        return '<a class="card" href="#' + esc(c.id) + '"><h3>' + esc(c.short) + '</h3>' +
          '<div class="nums">' + (list.length ? plural(list.length, 'новина', 'новини', 'новин') : 'важливих новин немає') + '</div>' +
          (top.length ? '<ul>' + top.map(function (it) { return '<li>' + esc(it.t) + '</li>'; }).join('') + '</ul>' : '') + '</a>';
      }).join('') + '</div>';
  }

  // ---------- маршрутизація ----------
  var current = null;
  function route() {
    var id = decodeURIComponent(location.hash.replace(/^#/, ''));
    var ci = P.committees.findIndex(function (c) { return c.id === id; });
    if (ci < 0) id = 'overview';
    if (current && current !== id) markSeen(current);
    current = id;
    if (ci < 0) renderOverview(); else renderCommittee(ci);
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
