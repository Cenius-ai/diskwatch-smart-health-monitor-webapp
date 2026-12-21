/* Sign-in card: inline validation, show/hide password, demo credential fill. */
(function () {
  'use strict';

  var DW = window.DW;
  var busy = false;

  document.addEventListener('DOMContentLoaded', function () {
    var form = document.getElementById('login-form');
    var errorBox = document.getElementById('login-error');
    var submit = document.getElementById('login-submit');
    var toggle = document.getElementById('toggle-password');
    var email = document.getElementById('email');
    var password = document.getElementById('password');

    var params = new URLSearchParams(window.location.search);
    var next = params.get('next');
    if (!next || next.charAt(0) !== '/' || next.charAt(1) === '/') next = '/';

    function showFieldError(field, message) {
      var node = document.getElementById(field + '-error');
      var input = document.getElementById(field);
      if (node) {
        node.textContent = message || '';
        node.hidden = !message;
      }
      if (input) {
        if (message) input.setAttribute('aria-invalid', 'true');
        else input.removeAttribute('aria-invalid');
      }
    }

    toggle.addEventListener('click', function () {
      var revealing = password.type === 'password';
      password.type = revealing ? 'text' : 'password';
      toggle.setAttribute('aria-pressed', revealing ? 'true' : 'false');
      toggle.textContent = revealing ? 'Hide' : 'Show';
      toggle.setAttribute('aria-label', revealing ? 'Hide password' : 'Show password');
      password.focus();
    });

    document.getElementById('demo-fill').addEventListener('click', function () {
      email.value = 'cenius@cenius.ai';
      password.value = 'cenius';
      showFieldError('email', '');
      showFieldError('password', '');
      DW.hideBanner(errorBox);
      submit.focus();
    });

    form.addEventListener('submit', function (event) {
      event.preventDefault();
      if (busy) return;

      DW.hideBanner(errorBox);
      showFieldError('email', '');
      showFieldError('password', '');

      var emailValue = email.value.trim();
      var passwordValue = password.value;
      var invalid = false;

      if (!emailValue) {
        showFieldError('email', 'Email or username is required');
        invalid = true;
      } else if (emailValue.indexOf('@') > 0 && emailValue.indexOf('.', emailValue.indexOf('@')) < 0) {
        showFieldError('email', 'That email address is missing a domain');
        invalid = true;
      }
      if (!passwordValue) {
        showFieldError('password', 'Password is required');
        invalid = true;
      }
      if (invalid) {
        var firstInvalid = form.querySelector('[aria-invalid="true"]') || email;
        firstInvalid.focus();
        return;
      }

      busy = true;
      submit.disabled = true;
      submit.textContent = 'Signing in…';
      email.disabled = true;
      password.disabled = true;

      DW.api('/api/login', { method: 'POST', body: { email: emailValue, password: passwordValue } })
        .then(function () {
          window.location.replace(next);
        })
        .catch(function (err) {
          busy = false;
          submit.disabled = false;
          submit.textContent = 'Sign in';
          email.disabled = false;
          password.disabled = false;

          if (err.status === 401) {
            DW.showBanner(errorBox, 'Email or password is incorrect.');
            password.focus();
            password.select();
            return;
          }
          if (err.status === 429) {
            DW.showBanner(errorBox, 'Too many attempts. Wait a minute and try again.');
            return;
          }
          if (err.status === 400 && err.data && err.data.fields) {
            Object.keys(err.data.fields).forEach(function (name) {
              showFieldError(name, err.data.fields[name]);
            });
            var firstField = form.querySelector('[aria-invalid="true"]');
            if (firstField) firstField.focus();
            return;
          }
          DW.showBanner(errorBox, 'Could not sign in right now. Try again.');
        });
    });

    email.focus();
  });
})();
