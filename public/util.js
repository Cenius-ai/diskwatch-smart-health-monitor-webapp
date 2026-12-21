/* Diskwatch shared front-end helpers: fetch wrapper, DOM builder, formatters.
   Everything renders through textContent/createElement — never innerHTML. */
(function () {
  'use strict';

  var DW = (window.DW = window.DW || {});

  DW.api = function (path, options) {
    var opts = Object.assign({ credentials: 'same-origin', headers: {} }, options || {});
    if (opts.body !== undefined && opts.body !== null) {
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(opts.body);
    }
    return fetch(path, opts).then(function (response) {
      return response.text().then(function (text) {
        var data = null;
        if (text) {
          try {
            data = JSON.parse(text);
          } catch (err) {
            data = null;
          }
        }
        if (!response.ok) {
          var error = new Error((data && data.error) || 'HTTP ' + response.status);
          error.status = response.status;
          error.data = data;
          throw error;
        }
        return data;
      });
    });
  };

  DW.el = function (tag, props, children) {
    var node = document.createElement(tag);
    if (props) {
      Object.keys(props).forEach(function (key) {
        var value = props[key];
        if (value === undefined || value === null) return;
        if (key === 'text') {
          node.textContent = String(value);
        } else if (key === 'class') {
          node.className = value;
        } else if (key === 'dataset') {
          Object.keys(value).forEach(function (name) {
            node.dataset[name] = value[name];
          });
        } else if (key.indexOf('on') === 0 && typeof value === 'function') {
          node.addEventListener(key.slice(2), value);
        } else if (key === 'html') {
          /* intentionally unsupported: never inject markup from data */
        } else if (key in node && key !== 'list' && key !== 'form') {
          try {
            node[key] = value;
          } catch (err) {
            node.setAttribute(key, value);
          }
        } else {
          node.setAttribute(key, value);
        }
      });
    }
    var list = children || [];
    list.forEach(function (child) {
      if (child === null || child === undefined || child === false) return;
      node.appendChild(typeof child === 'string' ? document.createTextNode(child) : child);
    });
    return node;
  };

  DW.clear = function (node) {
    while (node && node.firstChild) node.removeChild(node.firstChild);
  };

  DW.fmtBytes = function (bytes) {
    if (!bytes || bytes <= 0) return '—';
    var units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
    var value = bytes;
    var index = 0;
    while (value >= 1000 && index < units.length - 1) {
      value = value / 1000;
      index += 1;
    }
    var digits = value >= 10 || index === 0 ? 0 : 1;
    return value.toFixed(digits) + ' ' + units[index];
  };

  DW.fmtAgo = function (iso) {
    var t = Date.parse(iso);
    if (isNaN(t)) return 'unknown';
    var seconds = Math.round((Date.now() - t) / 1000);
    if (seconds < 0) seconds = 0;
    if (seconds < 45) return 'just now';
    if (seconds < 90) return '1 min ago';
    if (seconds < 3600) return Math.round(seconds / 60) + ' min ago';
    if (seconds < 7200) return '1 h ago';
    if (seconds < 86400) return Math.round(seconds / 3600) + ' h ago';
    return Math.round(seconds / 86400) + ' d ago';
  };

  DW.fmtClock = function (iso) {
    var t = Date.parse(iso);
    if (isNaN(t)) return '—';
    var date = new Date(t);
    var hh = String(date.getHours()).padStart(2, '0');
    var mm = String(date.getMinutes()).padStart(2, '0');
    return hh + ':' + mm;
  };

  DW.fmtDay = function (iso) {
    var t = Date.parse(iso);
    if (isNaN(t)) return '—';
    var date = new Date(t);
    return date.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  };

  DW.verdictLabel = function (verdict) {
    if (verdict === 'failing') return 'Failing';
    if (verdict === 'warning') return 'Warning';
    return 'Passed';
  };

  DW.verdictTag = function (verdict, text) {
    return DW.el('span', {
      class: 'verdict-tag verdict--' + verdict,
      text: text || DW.verdictLabel(verdict)
    });
  };

  DW.rowChip = function (verdict) {
    var label = verdict === 'passed' ? 'ok' : verdict === 'warning' ? 'warning' : 'failing';
    return DW.el('span', { class: 'chip chip--' + (verdict === 'passed' ? 'ok' : verdict), text: label });
  };

  DW.goLogin = function () {
    var next = window.location.pathname + window.location.search;
    window.location.replace('/login?next=' + encodeURIComponent(next));
  };

  DW.handleError = function (err) {
    if (err && err.status === 401) {
      DW.goLogin();
      return true;
    }
    return false;
  };

  DW.showBanner = function (node, message, kind) {
    if (!node) return;
    node.className = 'banner banner--' + (kind || 'error');
    node.textContent = message;
    node.hidden = false;
  };

  DW.hideBanner = function (node) {
    if (!node) return;
    node.hidden = true;
    node.textContent = '';
  };

  DW.setFieldErrors = function (form, fields) {
    if (!form) return;
    var inputs = form.querySelectorAll('input, select, textarea');
    Array.prototype.forEach.call(inputs, function (input) {
      input.removeAttribute('aria-invalid');
    });
    var messages = form.querySelectorAll('[data-error-for]');
    Array.prototype.forEach.call(messages, function (message) {
      message.hidden = true;
      message.textContent = '';
    });
    if (!fields) return;
    Object.keys(fields).forEach(function (name) {
      var message = form.querySelector('[data-error-for="' + name + '"]');
      if (message) {
        message.textContent = fields[name];
        message.hidden = false;
      }
      var input = form.querySelector('[name="' + name + '"]');
      if (input) input.setAttribute('aria-invalid', 'true');
    });
  };

  DW.focusFirstField = function (form) {
    if (!form) return;
    var first = form.querySelector('input:not([type="hidden"]), select, textarea');
    if (first) first.focus();
  };

  DW.mountShell = function () {
    var emailNode = document.getElementById('nav-email');
    var signout = document.getElementById('signout');
    if (signout) {
      signout.addEventListener('click', function () {
        signout.disabled = true;
        DW.api('/api/logout', { method: 'POST' })
          .catch(function () {
            return null;
          })
          .then(function () {
            window.location.replace('/login');
          });
      });
    }
    return DW.api('/api/me')
      .then(function (me) {
        if (emailNode && me && me.email) emailNode.textContent = me.email;
        return me;
      })
      .catch(function (err) {
        DW.handleError(err);
        throw err;
      });
  };

  DW.tweenNumber = function (node, target, suffix) {
    if (!node) return;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var end = typeof target === 'number' ? target : 0;
    var text = String(target) + (suffix || '');
    if (reduce || end <= 0 || !isFinite(end)) {
      node.textContent = text;
      return;
    }
    var start = 0;
    var started = null;
    var duration = 260;
    function step(now) {
      if (started === null) started = now;
      var progress = Math.min(1, (now - started) / duration);
      var value = Math.round(start + (end - start) * progress);
      node.textContent = value + (suffix || '');
      if (progress < 1) window.requestAnimationFrame(step);
      else node.textContent = text;
    }
    window.requestAnimationFrame(step);
  };

  DW.shake = function (node) {
    if (!node) return;
    node.classList.remove('shake');
    /* restart the animation */
    void node.offsetWidth;
    node.classList.add('shake');
    window.setTimeout(function () {
      node.classList.remove('shake');
    }, 200);
  };
})();
