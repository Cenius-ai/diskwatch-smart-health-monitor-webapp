/* Boots the shared shell (signed-in identity + sign out) on pages whose own
   script does not need to fetch drive data. */
(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    if (window.DW && document.getElementById('nav-email')) {
      window.DW.mountShell().catch(function () {
        /* 401 already redirected to the login card */
      });
    }
  });
})();
