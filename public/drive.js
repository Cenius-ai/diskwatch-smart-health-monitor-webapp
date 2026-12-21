/* Drive detail: verdict banner, temperature windows, SMART table with inline
   threshold editing, identity editing and delete. */
(function () {
  'use strict';

  var DW = window.DW;
  var driveId = '';
  var currentWindow = '24h';
  var state = { drive: null, busy: false, windowBusy: false };

  document.addEventListener('DOMContentLoaded', init);

  function init() {
    DW.mountShell().catch(function () {
      /* 401 already redirected */
    });
    var parts = window.location.pathname.split('/');
    driveId = parts.length > 2 ? parts[2] : '';
    wireWindowSwitch();
    wireEdit();
    wireDelete();
    loadDrive();
  }

  /* ------------------------------------------------------------- data load */

  function loadDrive() {
    DW.hideBanner(document.getElementById('drive-error'));
    return DW.api('/api/drives/' + encodeURIComponent(driveId))
      .then(function (drive) {
        state.drive = drive;
        document.getElementById('drive-body').hidden = false;
        document.getElementById('drive-missing').hidden = true;
        document.title = drive.label + ' · Diskwatch SMART Health Monitor';
        document.getElementById('crumb-label').textContent = drive.label;
        renderVerdict(drive);
        renderIdentity(drive);
        renderTable(drive);
        fillEditForm(drive);
        loadWindow(currentWindow);
      })
      .catch(function (err) {
        if (DW.handleError(err)) return;
        if (err.status === 404) {
          showMissing();
          return;
        }
        showBannerWithRetry(
          document.getElementById('drive-error'),
          'Could not load this drive: ' + (err.message || 'unknown error') + '.',
          loadDrive
        );
      });
  }

  function showMissing() {
    document.getElementById('drive-body').hidden = true;
    document.getElementById('drive-missing').hidden = false;
    document.title = 'Drive not found · Diskwatch SMART Health Monitor';
    document.getElementById('crumb-label').textContent = 'Not found';
  }

  function showBannerWithRetry(node, message, retry) {
    DW.clear(node);
    node.appendChild(DW.el('span', { text: message }));
    node.appendChild(
      DW.el('button', {
        class: 'btn btn-ghost',
        type: 'button',
        text: 'Retry',
        onclick: retry
      })
    );
    node.className = 'banner banner--error';
    node.hidden = false;
  }

  /* --------------------------------------------------------------- verdict */

  function renderVerdict(drive) {
    var banner = document.getElementById('verdict-banner');
    var previous = banner.dataset.verdict;
    banner.dataset.verdict = drive.verdict;
    if (previous && previous !== drive.verdict) DW.shake(banner);

    document.getElementById('verdict-title').textContent = 'Verdict: ' + DW.verdictLabel(drive.verdict);

    var tag = document.getElementById('verdict-tag');
    tag.className = 'verdict-tag verdict--' + drive.verdict;
    tag.textContent = DW.verdictLabel(drive.verdict);
    tag.hidden = false;

    document.getElementById('verdict-sub').textContent =
      drive.model +
      ' · ' +
      drive.device_path +
      ' · ' +
      DW.fmtBytes(drive.capacity_bytes) +
      ' · last sample ' +
      (drive.latest_sample ? DW.fmtAgo(drive.latest_sample.recorded_at) : 'none yet');

    var list = document.getElementById('reason-list');
    DW.clear(list);
    if (drive.reasons && drive.reasons.length) {
      drive.reasons.forEach(function (reason) {
        list.appendChild(DW.el('li', { text: reason.message }));
      });
    } else {
      list.appendChild(
        DW.el('li', {
          class: 'verdict-clear',
          text: 'Every attribute is inside its threshold and the drive is running cool.'
        })
      );
    }
  }

  /* -------------------------------------------------------------- identity */

  function renderIdentity(drive) {
    var facts = document.getElementById('identity-facts');
    DW.clear(facts);
    [
      ['label', drive.label],
      ['model', drive.model],
      ['serial', drive.serial],
      ['device', drive.device_path],
      ['capacity', DW.fmtBytes(drive.capacity_bytes)],
      ['attributes', String(drive.attribute_count ? drive.attribute_count : 0) + ' rows'],
      ['updated', DW.fmtAgo(drive.updated_at)]
    ].forEach(function (pair) {
      facts.appendChild(
        DW.el('div', null, [DW.el('dt', { text: pair[0] }), DW.el('dd', { text: pair[1] })])
      );
    });
  }

  /* ----------------------------------------------------------- SMART table */

  function renderTable(drive) {
    var body = document.getElementById('smart-body');
    DW.clear(body);

    (drive.attributes || []).forEach(function (attribute) {
      var thresholdCell = DW.el('td', {
        class: 'num threshold-cell' + (attribute.at_threshold ? ' at-threshold' : ''),
        dataset: { label: 'Threshold' }
      });
      var thresholdButton = DW.el('button', {
        type: 'button',
        class: 'threshold-btn',
        text: String(attribute.threshold),
        'aria-label': 'Threshold for ' + attribute.name + ', currently ' + attribute.threshold + '. Activate to edit.'
      });
      thresholdButton.addEventListener('click', function () {
        startThresholdEdit(thresholdCell, attribute);
      });
      thresholdCell.appendChild(thresholdButton);

      body.appendChild(
        DW.el('tr', null, [
          DW.el('td', { class: 'num', dataset: { label: 'ID' }, text: String(attribute.smart_id) }),
          DW.el('td', { dataset: { label: 'Attribute' } }, [
            DW.el('span', { class: 'attr-name', text: attribute.name })
          ]),
          DW.el('td', { dataset: { label: 'Type' } }, [
            DW.el('span', { class: 'attr-type', text: attribute.attr_type })
          ]),
          DW.el('td', { class: 'num', dataset: { label: 'Value' }, text: String(attribute.normalized_value) }),
          DW.el('td', { class: 'num', dataset: { label: 'Worst' }, text: String(attribute.worst) }),
          thresholdCell,
          DW.el('td', { class: 'num', dataset: { label: 'Raw' }, text: String(attribute.raw_value) }),
          DW.el('td', { dataset: { label: 'Verdict' } }, [DW.rowChip(attribute.row_verdict)])
        ])
      );
    });
  }

  function startThresholdEdit(cell, attribute) {
    if (cell.querySelector('input')) return;
    DW.clear(cell);

    var input = DW.el('input', {
      type: 'number',
      min: '0',
      max: '255',
      step: '1',
      inputmode: 'numeric',
      value: String(attribute.threshold),
      'aria-label': 'New threshold for ' + attribute.name + ', 0 to 255'
    });
    var error = DW.el('span', { class: 'threshold-error', hidden: true });

    var save = DW.el('button', { type: 'button', class: 'btn btn-ghost threshold-save', text: 'Save' });
    var cancel = DW.el('button', { type: 'button', class: 'btn btn-ghost threshold-save', text: 'Cancel' });

    cell.appendChild(DW.el('span', { class: 'threshold-editor' }, [input, save, cancel]));
    cell.appendChild(DW.el('span', { class: 'threshold-hint', text: '0–255 · Enter saves · Esc cancels' }));
    cell.appendChild(error);

    input.focus();
    input.select();

    function restore() {
      renderTable(state.drive);
    }

    function commit() {
      var raw = input.value.trim();
      var value = Number(raw);
      if (raw === '' || !isFinite(value) || Math.floor(value) !== value || value < 0 || value > 255) {
        error.textContent = 'Threshold must be a whole number between 0 and 255';
        error.hidden = false;
        input.setAttribute('aria-invalid', 'true');
        input.focus();
        input.select();
        return;
      }

      input.disabled = true;
      save.disabled = true;
      cancel.disabled = true;
      error.hidden = true;

      DW.api(
        '/api/drives/' +
          encodeURIComponent(driveId) +
          '/attributes/' +
          encodeURIComponent(attribute.id),
        { method: 'PUT', body: { threshold: value } }
      )
        .then(function (result) {
          attribute.threshold = result.threshold;
          attribute.row_verdict = result.row_verdict;
          attribute.at_threshold = attribute.normalized_value <= result.threshold;
          state.drive.verdict = result.drive_verdict;
          state.drive.reasons = result.reasons || [];
          renderTable(state.drive);
          renderVerdict(state.drive);
          document.getElementById('chart-status').textContent =
            'Threshold saved · ' + attribute.name + ' is now ' + (result.row_verdict === 'passed' ? 'ok' : result.row_verdict) + '.';
        })
        .catch(function (err) {
          input.disabled = false;
          save.disabled = false;
          cancel.disabled = false;
          if (DW.handleError(err)) return;
          if (err.status === 400 && err.data && err.data.message) {
            error.textContent = err.data.message;
          } else {
            error.textContent = 'Could not save that threshold. Try again.';
          }
          error.hidden = false;
          input.setAttribute('aria-invalid', 'true');
          input.focus();
          input.select();
        });
    }

    save.addEventListener('click', commit);
    cancel.addEventListener('click', restore);
    input.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') {
        event.preventDefault();
        commit();
      } else if (event.key === 'Escape') {
        event.preventDefault();
        restore();
      }
    });
  }

  /* ------------------------------------------------------ temperature chart */

  function wireWindowSwitch() {
    var buttons = document.querySelectorAll('.seg-btn');
    Array.prototype.forEach.call(buttons, function (button) {
      button.addEventListener('click', function () {
        var value = button.dataset.window;
        if (!value || value === currentWindow) return;
        currentWindow = value;
        Array.prototype.forEach.call(buttons, function (other) {
          other.setAttribute('aria-pressed', other === button ? 'true' : 'false');
        });
        loadWindow(value);
      });
    });
  }

  function loadWindow(name) {
    if (!state.drive || state.windowBusy) return;
    state.windowBusy = true;

    var host = document.getElementById('chart-host');
    var status = document.getElementById('chart-status');
    var existingError = document.getElementById('chart-error');
    if (existingError) existingError.remove();

    host.classList.add('is-loading');
    status.textContent = 'Loading the ' + name + ' window…';

    DW.api('/api/drives/' + encodeURIComponent(driveId) + '/temperature?window=' + encodeURIComponent(name))
      .then(function (payload) {
        state.windowBusy = false;
        host.classList.remove('is-loading');
        status.textContent = '';
        renderReadout(payload);
        DW.drawChart(host, payload);
      })
      .catch(function (err) {
        state.windowBusy = false;
        host.classList.remove('is-loading');
        status.textContent = '';
        if (DW.handleError(err)) return;
        var box = DW.el('div', { class: 'chart-error', id: 'chart-error' }, [
          DW.el('span', { text: 'Could not load the ' + name + ' window: ' + (err.message || 'unknown error') + '.' }),
          DW.el('button', {
            class: 'btn btn-ghost',
            type: 'button',
            text: 'Retry',
            onclick: function () {
              loadWindow(currentWindow);
            }
          })
        ]);
        host.parentNode.appendChild(box);
      });
  }

  function renderReadout(payload) {
    document.getElementById('temp-current').textContent =
      typeof payload.current === 'number' ? payload.current + ' °C' : '—';
    document.getElementById('temp-min').textContent =
      typeof payload.min === 'number' ? payload.min + ' °C' : '—';
    document.getElementById('temp-max').textContent =
      typeof payload.max === 'number' ? payload.max + ' °C' : '—';
    document.getElementById('temp-count').textContent = String(payload.count || 0);
  }

  /* ---------------------------------------------------------------- editing */

  function fillEditForm(drive) {
    var form = document.getElementById('edit-form');
    form.querySelector('[name="label"]').value = drive.label;
    form.querySelector('[name="model"]').value = drive.model;
    form.querySelector('[name="serial"]').value = drive.serial;
    form.querySelector('[name="device_path"]').value = drive.device_path;
  }

  function wireEdit() {
    var toggle = document.getElementById('edit-toggle');
    var form = document.getElementById('edit-form');
    var cancel = document.getElementById('edit-cancel');

    toggle.addEventListener('click', function () {
      var opening = form.hidden;
      form.hidden = !opening;
      toggle.setAttribute('aria-expanded', opening ? 'true' : 'false');
      if (opening) {
        if (state.drive) fillEditForm(state.drive);
        document.getElementById('e-label').focus();
      } else {
        DW.setFieldErrors(form, null);
      }
    });

    cancel.addEventListener('click', function () {
      form.hidden = true;
      toggle.setAttribute('aria-expanded', 'false');
      DW.setFieldErrors(form, null);
      if (state.drive) fillEditForm(state.drive);
    });

    form.addEventListener('submit', submitEdit);
  }

  function submitEdit(event) {
    event.preventDefault();
    if (state.busy) return;

    var form = event.currentTarget;
    var submit = document.getElementById('edit-save');
    DW.setFieldErrors(form, null);

    var values = {
      label: form.querySelector('[name="label"]').value.trim(),
      model: form.querySelector('[name="model"]').value.trim(),
      serial: form.querySelector('[name="serial"]').value.trim(),
      device_path: form.querySelector('[name="device_path"]').value.trim()
    };

    var fields = {};
    if (!values.label) fields.label = 'Label is required';
    if (!values.model) fields.model = 'Model is required';
    if (!values.serial) fields.serial = 'Serial is required';
    if (!values.device_path) fields.device_path = 'Device path is required';
    else if (values.device_path.charAt(0) !== '/') fields.device_path = 'Device path must start with /';

    if (Object.keys(fields).length) {
      DW.setFieldErrors(form, fields);
      var firstInvalid = form.querySelector('[aria-invalid="true"]');
      if (firstInvalid) firstInvalid.focus();
      return;
    }

    state.busy = true;
    submit.disabled = true;
    submit.textContent = 'Saving…';

    DW.api('/api/drives/' + encodeURIComponent(driveId), { method: 'PUT', body: values })
      .then(function (drive) {
        state.busy = false;
        submit.disabled = false;
        submit.textContent = 'Save changes';
        state.drive.label = drive.label;
        state.drive.model = drive.model;
        state.drive.serial = drive.serial;
        state.drive.device_path = drive.device_path;
        state.drive.updated_at = drive.updated_at;
        document.title = drive.label + ' · Diskwatch SMART Health Monitor';
        document.getElementById('crumb-label').textContent = drive.label;
        renderVerdict(state.drive);
        renderIdentity(state.drive);
        document.getElementById('edit-form').hidden = true;
        document.getElementById('edit-toggle').setAttribute('aria-expanded', 'false');
        document.getElementById('chart-status').textContent = 'Drive details saved.';
      })
      .catch(function (err) {
        state.busy = false;
        submit.disabled = false;
        submit.textContent = 'Save changes';
        if (DW.handleError(err)) return;
        if (err.status === 400 && err.data && err.data.fields) {
          DW.setFieldErrors(form, err.data.fields);
          var firstInvalid = form.querySelector('[aria-invalid="true"]');
          if (firstInvalid) firstInvalid.focus();
          return;
        }
        DW.showBanner(
          document.getElementById('drive-error'),
          'Could not save the drive: ' + (err.message || 'unknown error') + '.',
          'error'
        );
      });
  }

  /* ---------------------------------------------------------------- delete */

  function wireDelete() {
    var dialog = document.getElementById('delete-dialog');
    var open = document.getElementById('delete-open');
    var confirmButton = document.getElementById('delete-confirm');

    open.addEventListener('click', function () {
      var subtitle = document.getElementById('delete-sub');
      if (state.drive) {
        subtitle.textContent =
          state.drive.label + ' (' + state.drive.serial + ') and its SMART attributes and temperature samples will be removed. This cannot be undone.';
      }
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', 'true');
      confirmButton.focus();
    });

    Array.prototype.forEach.call(dialog.querySelectorAll('[data-close-dialog]'), function (button) {
      button.addEventListener('click', function () {
        dialog.close();
      });
    });

    confirmButton.addEventListener('click', function () {
      confirmButton.disabled = true;
      confirmButton.textContent = 'Deleting…';
      DW.api('/api/drives/' + encodeURIComponent(driveId), { method: 'DELETE' })
        .then(function () {
          window.location.replace('/');
        })
        .catch(function (err) {
          confirmButton.disabled = false;
          confirmButton.textContent = 'Delete drive';
          if (DW.handleError(err)) return;
          dialog.close();
          showBannerWithRetry(
            document.getElementById('drive-error'),
            'Could not delete this drive: ' + (err.message || 'unknown error') + '.',
            function () {
              loadDrive();
            }
          );
        });
    });
  }
})();
