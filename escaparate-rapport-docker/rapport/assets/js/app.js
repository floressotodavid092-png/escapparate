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

  var crmPages = [
    'contacts.html', 'contacts-detail.html', 'contacts-form.html',
    'tickets.html', 'meetings.html', 'meetings-form.html', 'meetings-detail.html'
  ];

  /* Reuse every existing destination, but expose a compact, predictable structure. */
  function initNavigation() {
    var nav = document.querySelector('.sb nav.nav');
    if (!nav || nav.dataset.structuralReady === 'true') return;

    var originalLinks = Array.from(nav.querySelectorAll('a[href]')).map(function (link) {
      return link.cloneNode(true);
    });
    var currentPath = window.location.pathname;
    var currentBase = baseOf(currentPath);
    var inCrm = crmPages.indexOf(currentBase) !== -1;
    var homePath = findLink(originalLinks, 'index.html');
    var homeHref = homePath ? homePath.getAttribute('href') : 'index.html';
    var contactsLink = findLink(originalLinks, 'contacts.html');
    var contactsHref = contactsLink ? contactsLink.getAttribute('href') : 'contacts.html';
    var chatLink = findLink(originalLinks, 'inbox.html');
    var chatHref = chatLink ? chatLink.getAttribute('href') : 'inbox.html';
    var meetingsLink = findLink(originalLinks, 'meetings.html');
    var meetingsHref = meetingsLink ? meetingsLink.getAttribute('href') : 'meetings.html';

    nav.textContent = '';
    nav.setAttribute('aria-label', 'Navegación principal');
    nav.dataset.structuralReady = 'true';

    var primary = section('', 'primary-nav');
    var home = makeLink(homeHref, 'Inicio', 'M3 11l9-8 9 8 M5 10v10h14V10');
    var chat = makeLink(chatHref, 'Chat', 'M4 4h16v12H8l-4 4z M8 9h8 M8 12h5');
    var crm = makeLink(contactsHref, 'CRM', 'M4 7h16v12H4z M4 11h16 M8 3v4 M16 3v4');
    if (sameRoute(urlOf(home), currentPath)) home.setAttribute('aria-current', 'page');
    if (currentBase === 'inbox.html') chat.setAttribute('aria-current', 'page');
    if (inCrm) crm.setAttribute('aria-current', 'page');
    primary.appendChild(home);
    primary.appendChild(chat);
    primary.appendChild(crm);
    nav.appendChild(primary);

    if (inCrm) {
      var crmNav = section('CRM', 'crm-nav');
      crmNav.classList.add('contextual-nav');
      crmNav.setAttribute('aria-label', 'Secciones del CRM');

      var information = section('INFORMACIÓN', 'crm-group');
      var clients = makeLink(contactsHref, 'Clientes', 'M16 21v-2a4 4 0 00-4-4H6a4 4 0 00-4 4v2 M9 11a4 4 0 100-8 4 4 0 000 8 M22 21v-2a4 4 0 00-3-3.87 M16 3.13a4 4 0 010 7.75');
      var tickets = makeLink('tickets.html', 'Tickets', 'M4 5h16v14H4z M4 9h16 M8 13h8 M8 16h5');
      if (['contacts.html', 'contacts-detail.html', 'contacts-form.html'].indexOf(currentBase) !== -1) clients.setAttribute('aria-current', 'page');
      if (currentBase === 'tickets.html') tickets.setAttribute('aria-current', 'page');
      information.appendChild(clients);
      information.appendChild(tickets);
      crmNav.appendChild(information);

      var followUp = section('SEGUIMIENTO', 'crm-group');
      var appointments = makeLink(meetingsHref, 'Citas', 'M8 2v4 M16 2v4 M3 10h18 M5 4h14a2 2 0 012 2v14a2 2 0 01-2 2H5a2 2 0 01-2-2V6a2 2 0 012-2z M8 14h3 M13 14h3 M8 18h3');
      if (['meetings.html', 'meetings-form.html', 'meetings-detail.html'].indexOf(currentBase) !== -1) appointments.setAttribute('aria-current', 'page');
      followUp.appendChild(appointments);
      crmNav.appendChild(followUp);
      nav.appendChild(crmNav);
    }

    /* Páginas con shell mínimo no traen el menú original: usar la lista de módulos conservados. */
    if (!originalLinks.length) {
      [['companies.html', 'Companies'], ['deals.html', 'Ofertas'], ['tasks.html', 'Tasks'], ['pipeline.html', 'Pipeline'],
       ['sales-report.html', 'Sales report'], ['leaderboard.html', 'Leaderboard'], ['sales-calendar.html', 'Sales calendar'],
       ['quote.html', 'Quote'], ['automations.html', 'Automations'], ['team.html', 'Team'],
       ['notifications.html', 'Notifications'], ['activity.html', 'Activity log'], ['settings.html', 'Settings'],
       ['help.html', 'Help center'], ['ui-components.html', 'UI components']].forEach(function (m) {
        originalLinks.push(makeLink(m[0], m[1], 'M5 12h14 M12 5l7 7-7 7'));
      });
    }

    var retained = section('MÓDULOS', 'modules-nav');
    var excluded = ['index.html', 'contacts.html', 'meetings.html', 'inbox.html'];
    originalLinks.forEach(function (link) {
      var page = baseOf(urlOf(link));
      if (excluded.indexOf(page) !== -1) return;
      link.removeAttribute('aria-current');
      if (sameRoute(urlOf(link), currentPath)) link.setAttribute('aria-current', 'page');
      retained.appendChild(link);
    });
    if (retained.querySelector('a')) nav.appendChild(retained);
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
