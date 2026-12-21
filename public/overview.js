/* Overview: verdict summary, attention queue and drive cards. */
(function () {
  'use strict';

  var DW = window.DW;
  var state = { drives: [], busy: false };

  document.addEventListener('DOMContentLoaded', init);

  function init() {
    DW.mountShell().catch(function () {
      /* the API helper already redirected on 401 */
    });

    document.getElementById('add-drive-btn').addEventListener('click', openAddDialog);

    var dialog = document.getElementById('add-drive-dialog');
    var form = document.getElementById('add-drive-form');
    Array.prototype.forEach.call(dialog.querySelectorAll('[data-close-dialog]'), function (button) {
      button.addEventListener('click', function () {
        dialog.close();
      });
    });
    dialog.addEventListener('close', function () {
      DW.setFieldErrors(form, null);
      DW.hideBanner(document.getElementById('add-drive-error'));
    });
    form.addEventListener('submit', submitAddDrive);

    renderSkeleton();
    loadDrives();

    // /drives/new is the overview with the create dialog already open.
    if (window.location.pathname === '/drives/new') openAddDialog();
  }

  function loadDrives() {
    DW.hideBanner(document.getElementById('drives-error'));
    return DW.api('/api/drives')
      .then(function (drives) {
        state.drives = drives || [];
        render();
      })
      .catch(function (err) {
        if (DW.handleError(err)) return;
        renderLoadError(err);
      });
  }

  function renderSkeleton() {
    var grid = document.getElementById('drive-grid');
    DW.clear(grid);
    for (var i = 0; i < 4; i += 1) {
      grid.appendChild(
        DW.el('div', { class: 'skeleton-card', 'aria-hidden': 'true' }, [
          DW.el('div', { class: 'skeleton skeleton-line skeleton-line--title' }),
          DW.el('div', { class: 'skeleton skeleton-line' }),
          DW.el('div', { class: 'skeleton skeleton-line' }),
          DW.el('div', { class: 'skeleton skeleton-line skeleton-line--short' })
        ])
      );
    }
    var strip = document.getElementById('kpi-strip');
    DW.clear(strip);
    for (var j = 0; j < 5; j += 1) {
      strip.appendChild(
        DW.el('div', { class: 'kpi', 'aria-hidden': 'true' }, [
          DW.el('div', { class: 'skeleton skeleton-line skeleton-line--short' }),
          DW.el('div', { class: 'skeleton skeleton-line skeleton-line--title' })
        ])
      );
    }
    document.getElementById('drives-meta').textContent = 'loading…';
  }

  function renderLoadError(err) {
    var box = document.getElementById('drives-error');
    DW.clear(box);
    box.appendChild(DW.el('span', { text: 'Could not load your drives: ' + (err.message || 'unknown error') + '.' }));
    box.appendChild(
      DW.el('button', {
        class: 'btn btn-ghost',
        type: 'button',
        text: 'Retry',
        onclick: function () {
          renderSkeleton();
          loadDrives();
        }
      })
    );
    box.className = 'banner banner--error';
    box.hidden = false;
    document.getElementById('drives-meta').textContent = 'unavailable';
  }

  function render() {
    renderKpis();
    renderAttention();
    renderDrives();
    document.getElementById('as-of').textContent = 'as of ' + DW.fmtClock(new Date().toISOString());
  }

  function kpiCell(label, value, note, tone, animateTo) {
    var valueNode = DW.el('p', { class: 'kpi-value', text: value });
    if (typeof animateTo === 'number') DW.tweenNumber(valueNode, animateTo);
    return DW.el('div', { class: 'kpi' + (tone ? ' kpi--' + tone : '') }, [
      DW.el('p', { class: 'kpi-label', text: label }),
      valueNode,
      DW.el('p', { class: 'kpi-note', text: note })
    ]);
  }

  function renderKpis() {
    var strip = document.getElementById('kpi-strip');
    DW.clear(strip);

    var failing = 0;
    var warning = 0;
    var passed = 0;
    var hottest = null;
    var capacity = 0;

    state.drives.forEach(function (drive) {
      if (drive.verdict === 'failing') failing += 1;
      else if (drive.verdict === 'warning') warning += 1;
      else passed += 1;
      if (typeof drive.hottest_24h === 'number') {
        if (hottest === null || drive.hottest_24h > hottest) hottest = drive.hottest_24h;
      }
      capacity += drive.capacity_bytes || 0;
    });

    strip.appendChild(kpiCell('Drives watched', String(state.drives.length), passed + ' passed · ' + warning + ' warning', '', state.drives.length));
    strip.appendChild(kpiCell('Failing', String(failing), failing ? 'at least one rule tripped' : 'none', failing ? 'bad' : 'ok', failing));
    strip.appendChild(kpiCell('Warning', String(warning), warning ? 'watch these drives' : 'none', warning ? 'warn' : 'ok', warning));
    strip.appendChild(kpiCell('Hottest 24h', hottest === null ? '—' : hottest + ' °C', 'limit ' + 55 + ' °C'));
    strip.appendChild(kpiCell('Raw capacity', DW.fmtBytes(capacity), capacity ? 'sum of watched drives' : 'no drives yet'));
  }

  function renderAttention() {
    var list = document.getElementById('attention-list');
    var meta = document.getElementById('attention-meta');
    DW.clear(list);

    var flagged = state.drives.filter(function (drive) {
      return drive.verdict !== 'passed';
    });

    meta.textContent = flagged.length ? flagged.length + ' drive' + (flagged.length === 1 ? '' : 's') : '';

    if (!flagged.length) {
      list.appendChild(DW.el('li', { class: 'attention-empty', text: 'All drives are inside their thresholds.' }));
      return;
    }

    flagged.forEach(function (drive) {
      var reason = drive.reasons && drive.reasons.length ? drive.reasons[0].message : 'Verdict ' + drive.verdict;
      list.appendChild(
        DW.el('li', { class: 'attention-item', dataset: { verdict: drive.verdict } }, [
          DW.el('a', { href: '/drives/' + encodeURIComponent(drive.id), text: drive.label }),
          DW.el('p', { class: 'attention-reason', text: reason })
        ])
      );
    });
  }

  function fact(label, value) {
    return DW.el('div', null, [
      DW.el('dt', { text: label }),
      DW.el('dd', { text: value })
    ]);
  }

  function driveCard(drive) {
    var latest = drive.latest_sample;
    var temperature =
      latest && typeof latest.celsius === 'number'
        ? DW.el('span', { class: 'drive-temp' }, [
            document.createTextNode(String(latest.celsius)),
            DW.el('span', { class: 'unit', text: ' °C' })
          ])
        : DW.el('span', { class: 'drive-temp', text: '—' });

    var children = [
      DW.el('div', { class: 'drive-card-top' }, [DW.verdictTag(drive.verdict), temperature]),
      DW.el('h3', { class: 'drive-label', text: drive.label }),
      DW.el('p', { class: 'drive-model', text: drive.model }),
      DW.el('dl', { class: 'facts' }, [
        fact('device', drive.device_path),
        fact('serial', drive.serial),
        fact('capacity', DW.fmtBytes(drive.capacity_bytes)),
        fact('last sample', latest ? DW.fmtAgo(latest.recorded_at) : 'none')
      ])
    ];

    if (drive.reasons && drive.reasons.length) {
      children.push(DW.el('p', { class: 'drive-reason', text: drive.reasons[0].message }));
    }
    children.push(DW.el('span', { class: 'drive-open', text: 'inspect attributes →' }));

    return DW.el(
      'a',
      {
        class: 'drive-card',
        href: '/drives/' + encodeURIComponent(drive.id),
        dataset: { verdict: drive.verdict, id: drive.id }
      },
      children
    );
  }

  function renderDrives() {
    var grid = document.getElementById('drive-grid');
    var meta = document.getElementById('drives-meta');
    DW.clear(grid);

    if (!state.drives.length) {
      meta.textContent = '0 drives';
      var empty = DW.el('div', { class: 'empty-state' }, [
        DW.el('p', { class: 'empty-mark', 'aria-hidden': 'true', text: '┌─ no drives ─┐' }),
        DW.el('h2', { text: 'No drives yet' }),
        DW.el('p', { text: 'Add your first drive to start watching its SMART health, temperature history and thresholds.' }),
        DW.el('button', {
          class: 'btn btn-accent',
          type: 'button',
          id: 'empty-add-drive',
          text: '+ Add drive',
          onclick: openAddDialog
        })
      ]);
      grid.appendChild(empty);
      var emptyButton = document.getElementById('empty-add-drive');
      if (emptyButton) emptyButton.focus();
      return;
    }

    meta.textContent =
      state.drives.length + ' drive' + (state.drives.length === 1 ? '' : 's') + ' · failing first';
    state.drives.forEach(function (drive) {
      grid.appendChild(driveCard(drive));
    });
  }

  function openAddDialog() {
    var dialog = document.getElementById('add-drive-dialog');
    var form = document.getElementById('add-drive-form');
    DW.setFieldErrors(form, null);
    DW.hideBanner(document.getElementById('add-drive-error'));
    if (typeof dialog.showModal === 'function') dialog.showModal();
    else dialog.setAttribute('open', 'true');
    DW.focusFirstField(form);
  }

  function readField(form, name) {
    var input = form.querySelector('[name="' + name + '"]');
    return input ? input.value.trim() : '';
  }

  function submitAddDrive(event) {
    event.preventDefault();
    if (state.busy) return;

    var form = event.currentTarget;
    var errorBox = document.getElementById('add-drive-error');
    var submit = document.getElementById('add-drive-submit');
    DW.hideBanner(errorBox);
    DW.setFieldErrors(form, null);

    var label = readField(form, 'label');
    var model = readField(form, 'model');
    var serial = readField(form, 'serial');
    var devicePath = readField(form, 'device_path');
    var capacityRaw = readField(form, 'capacity_gb');
    var temperatureRaw = readField(form, 'temperature');

    var fields = {};
    if (!label) fields.label = 'Label is required';
    if (!model) fields.model = 'Model is required';
    if (!serial) fields.serial = 'Serial is required';
    if (!devicePath) fields.device_path = 'Device path is required';
    else if (devicePath.charAt(0) !== '/') fields.device_path = 'Device path must start with /';

    var temperature = Number(temperatureRaw);
    if (temperatureRaw === '') fields.temperature = 'Temperature is required';
    else if (!isFinite(temperature) || Math.floor(temperature) !== temperature || temperature < 0 || temperature > 100) {
      fields.temperature = 'Temperature must be a whole number between 0 and 100';
    }

    var capacity = Number(capacityRaw);
    if (capacityRaw !== '' && (!isFinite(capacity) || capacity < 0)) {
      fields.capacity_gb = 'Capacity must be a positive number of gigabytes';
    }

    if (Object.keys(fields).length) {
      DW.setFieldErrors(form, fields);
      var firstInvalid = form.querySelector('[aria-invalid="true"]');
      if (firstInvalid) firstInvalid.focus();
      return;
    }

    state.busy = true;
    submit.disabled = true;
    submit.textContent = 'Adding…';

    DW.api('/api/drives', {
      method: 'POST',
      body: {
        label: label,
        model: model,
        serial: serial,
        device_path: devicePath,
        capacity_gb: capacityRaw === '' ? 0 : capacity,
        temperature: temperature
      }
    })
      .then(function (drive) {
        state.busy = false;
        submit.disabled = false;
        submit.textContent = 'Add drive';
        document.getElementById('add-drive-dialog').close();
        form.reset();
        form.querySelector('[name="capacity_gb"]').value = '4000';
        form.querySelector('[name="temperature"]').value = '40';
        return DW.api('/api/drives').then(function (drives) {
          state.drives = drives || [];
          render();
          var card = document.querySelector('.drive-card[data-id="' + drive.id + '"]');
          if (card) card.focus();
        });
      })
      .catch(function (err) {
        state.busy = false;
        submit.disabled = false;
        submit.textContent = 'Add drive';
        if (DW.handleError(err)) return;
        if (err.status === 400 && err.data && err.data.fields) {
          DW.setFieldErrors(form, err.data.fields);
          var firstInvalid = form.querySelector('[aria-invalid="true"]');
          if (firstInvalid) firstInvalid.focus();
          return;
        }
        DW.showBanner(errorBox, 'Could not add the drive: ' + (err.message || 'unknown error') + '. Nothing was saved.');
      });
  }
})();
