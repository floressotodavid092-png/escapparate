(function () {
  'use strict';

  var root = document.documentElement;
  var themeKey = 'theme-' + (document.body.dataset.app || 'app');

  /* Keep the existing visual preference while making light the default. */
  try {
    var savedTheme = localStorage.getItem(themeKey);
    if (savedTheme) root.dataset.theme = savedTheme;
  } catch (error) {
    /* Storage can be unavailable in private browsing. */
  }

  function icon(path) {
    var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('class', 'i');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.8');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    svg.setAttribute('aria-hidden', 'true');
    var p = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    p.setAttribute('d', path);
    svg.appendChild(p);
    return svg;
  }

  function urlOf(link) {
    try { return new URL(link.getAttribute('href'), window.location.href).href; }
    catch (error) { return link.getAttribute('href') || ''; }
  }

  function routeOf(url) {
    try { return new URL(url, window.location.href).pathname; }
    catch (error) { return url || ''; }
  }

  function baseOf(url) {
    return routeOf(url).split('/').filter(Boolean).pop() || 'index.html';
  }

  function sameRoute(url, currentPath) {
    return routeOf(url).replace(/index\.html$/, '') === currentPath.replace(/index\.html$/, '');
  }

  function findLink(links, page) {
    return links.find(function (link) { return baseOf(urlOf(link)) === page; });
  }

  function section(title, className) {
    var el = document.createElement('div');
    el.className = 'nav-section' + (className ? ' ' + className : '');
    if (title) {
      var label = document.createElement('div');
      label.className = 'lbl';
      label.textContent = title;
      el.appendChild(label);
    }
    return el;
  }

  function makeLink(href, label, iconPath) {
    var link = document.createElement('a');
    link.href = href;
    link.appendChild(icon(iconPath));
    var text = document.createElement('span');
    text.textContent = label;
    link.appendChild(text);
    return link;
  }

  /* Navegación única y consistente. Los módulos heredados de la plantilla sin funcionalidad real no se exponen (sus archivos se conservan). */
  var NAV = [
    { href: 'index.html', label: 'Inicio', icon: 'M3 11l9-8 9 8 M5 10v10h14V10', pages: ['index.html'] },
    { href: 'inbox.html', label: 'Chat', icon: 'M4 4h16v12H8l-4 4z M8 9h8 M8 12h5', pages: ['inbox.html'] },
    { href: 'contacts.html', label: 'Clientes', icon: 'M16 21v-2a4 4 0 00-4-4H6a4 4 0 00-4 4v2 M9 11a4 4 0 100-8 4 4 0 000 8 M22 21v-2a4 4 0 00-3-3.87 M16 3.13a4 4 0 010 7.75', pages: ['contacts.html', 'contacts-detail.html'] },
    { href: 'pipeline.html', label: 'Journey comercial', icon: 'M3 6h6v4H3z M15 6h6v4h-6z M9 8h6 M3 14h6v4H3z M15 14h6v4h-6z M9 16h6', pages: ['pipeline.html'] },
    { href: 'meetings.html', label: 'Agenda', icon: 'M8 2v4 M16 2v4 M3 10h18 M5 4h14a2 2 0 012 2v14a2 2 0 01-2 2H5a2 2 0 01-2-2V6a2 2 0 012-2z', pages: ['meetings.html'] },
    { href: 'tickets.html', label: 'Tickets', icon: 'M4 5h16v14H4z M4 9h16 M8 13h8 M8 16h5', pages: ['tickets.html'] },
    { href: 'marketing.html', label: 'Marketing y ventas', icon: 'M3 11v2a1 1 0 001 1h3l5 4V6L7 10H4a1 1 0 00-1 1z M16 9a4 4 0 010 6', pages: ['marketing.html'] },
    { href: 'admin.html', label: 'Administración', icon: 'M12 15a3 3 0 100-6 3 3 0 000 6z M19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1a1.7 1.7 0 001.5-1.1 1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z', pages: ['admin.html'] }
  ];

  function initNavigation() {
    var brand = document.querySelector('.sb .brand');
    if (brand) {
      brand.setAttribute('href', 'index.html');
      brand.innerHTML = '<span class="mk">E</span><span>ESCAPPARATE<small>CRM</small></span>';
    }
    var foot = document.querySelector('.sb .foot');
    if (foot) foot.innerHTML = '<a href="../../index.html?logout=1">Cerrar sesión</a>';
    if (document.title.indexOf('|') !== -1) document.title = document.title.split('|')[0].trim() + ' | ESCAPPARATE CRM';

    var nav = document.querySelector('.sb nav.nav');
    if (!nav || nav.dataset.structuralReady === 'true') return;
    var current = baseOf(window.location.pathname);
    nav.textContent = '';
    nav.setAttribute('aria-label', 'Navegación principal');
    nav.dataset.structuralReady = 'true';

    function build(item) {
      var link = makeLink(item.href, item.label, item.icon);
      if (item.pages.indexOf(current) !== -1) link.setAttribute('aria-current', 'page');
      return link;
    }
    var primary = section('', 'primary-nav');
    NAV.forEach(function (entry) {
      primary.appendChild(build(entry));
    });
    nav.appendChild(primary);
    NAV.forEach(function (entry) {
      if (!entry.items) return;
      var group = section(entry.section, 'crm-nav');
      group.setAttribute('aria-label', 'Secciones de ' + entry.section);
      entry.items.forEach(function (item) { group.appendChild(build(item)); });
      nav.appendChild(group);
    });
  }

  initNavigation();

  /* Existing visual behaviors. */
  document.querySelectorAll('[data-theme-toggle]').forEach(function (button) {
    button.addEventListener('click', function () {
      var theme = root.dataset.theme === 'dark' ? 'light' : 'dark';
      root.dataset.theme = theme;
      try { localStorage.setItem(themeKey, theme); } catch (error) { /* optional */ }
    });
  });

  document.querySelectorAll('[data-burger]').forEach(function (button) {
    button.addEventListener('click', function () {
      var open = document.body.classList.toggle('nav-open');
      button.setAttribute('aria-expanded', String(open));
    });
  });

  document.addEventListener('click', function (event) {
    if (document.body.classList.contains('nav-open') && !event.target.closest('.sb,[data-burger]')) {
      document.body.classList.remove('nav-open');
    }
  });

  document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape' && document.body.classList.contains('nav-open')) {
      document.body.classList.remove('nav-open');
      var burger = document.querySelector('[data-burger]');
      if (burger) {
        burger.setAttribute('aria-expanded', 'false');
        burger.focus();
      }
    }
  });

  /* table search and status filter */
  document.querySelectorAll('[data-table]').forEach(function (table) {
    var id = table.dataset.table;
    var query = document.querySelector('[data-search="' + id + '"]');
    var chips = document.querySelectorAll('[data-chip="' + id + '"]');
    var status = 'all';

    function run() {
      var value = (query && query.value || '').toLowerCase();
      table.querySelectorAll('tbody tr').forEach(function (row) {
        var ok = (!value || row.textContent.toLowerCase().indexOf(value) > -1) && (status === 'all' || row.dataset.status === status);
        row.hidden = !ok;
      });
    }

    if (query) query.addEventListener('input', run);
    chips.forEach(function (chip) {
      chip.addEventListener('click', function () {
        chips.forEach(function (item) { item.setAttribute('aria-pressed', 'false'); });
        chip.setAttribute('aria-pressed', 'true');
        status = chip.dataset.value;
        run();
      });
    });

    table.querySelectorAll('th[data-sort]').forEach(function (th) {
      th.addEventListener('click', function () {
        var index = Array.prototype.indexOf.call(th.parentNode.children, th);
        var body = table.querySelector('tbody');
        var rows = Array.prototype.slice.call(body.rows);
        var direction = th.dataset.dir === 'asc' ? -1 : 1;
        th.dataset.dir = direction === 1 ? 'asc' : 'desc';
        rows.sort(function (a, b) {
          var x = (a.cells[index].dataset.v || a.cells[index].textContent);
          var y = (b.cells[index].dataset.v || b.cells[index].textContent);
          var nx = parseFloat(x);
          var ny = parseFloat(y);
          return (isNaN(nx) || isNaN(ny) ? x.localeCompare(y) : nx - ny) * direction;
        });
        rows.forEach(function (row) { body.appendChild(row); });
      });
      th.setAttribute('tabindex', '0');
      th.setAttribute('aria-sort', th.dataset.dir === 'desc' ? 'descending' : th.dataset.dir === 'asc' ? 'ascending' : 'none');
      th.addEventListener('keydown', function (event) {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          th.click();
        }
      });
    });
  });

  /* select all */
  document.querySelectorAll('[data-all]').forEach(function (all) {
    all.addEventListener('change', function () {
      var table = all.closest('table');
      if (!table) return;
      table.querySelectorAll('tbody input[type=checkbox]').forEach(function (checkbox) { checkbox.checked = all.checked; });
    });
  });

  /* tabs */
  document.querySelectorAll('[data-tabs]').forEach(function (wrapper) {
    var buttons = wrapper.querySelectorAll('.tabs button');
    var panels = wrapper.querySelectorAll('[data-panel]');
    buttons.forEach(function (button, index) {
      button.addEventListener('click', function () {
        buttons.forEach(function (item) { item.setAttribute('aria-selected', 'false'); });
        button.setAttribute('aria-selected', 'true');
        panels.forEach(function (panel, panelIndex) { panel.hidden = panelIndex !== index; });
      });
    });
  });

  /* toggles */
  document.querySelectorAll('.tg').forEach(function (toggle) {
    toggle.addEventListener('click', function () {
      toggle.setAttribute('aria-checked', toggle.getAttribute('aria-checked') === 'true' ? 'false' : 'true');
    });
  });

  /* Existing demo forms remain visibly marked as demos; no data is persisted. */
  document.querySelectorAll('form[data-demo]').forEach(function (form) {
    form.addEventListener('submit', function (event) {
      event.preventDefault();
      var button = form.querySelector('[type=submit]');
      if (button) {
        var original = button.textContent;
        button.textContent = 'Saved';
        window.setTimeout(function () { button.textContent = original; }, 1400);
      }
    });
  });
})();
