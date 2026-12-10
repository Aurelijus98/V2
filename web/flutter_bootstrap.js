{{flutter_js}}
{{flutter_build_config}}

(function () {
  var started = false;
  var hidden = false;
  // ONE splash: this page's, kept until the app reports its first globe
  // frame (it calls auroraHideBoot), then faded out once (~300 ms).
  function hideBoot() {
    if (hidden) return;
    hidden = true;
    started = true;
    var boot = document.getElementById('boot');
    if (boot) {
      boot.classList.add('gone');
      setTimeout(function () { boot.remove(); }, 400);
    }
  }
  window.auroraHideBoot = hideBoot;
  // Safety net: never leave the splash up for good if the app never says.
  setTimeout(hideBoot, 90000);
  function showBootError(err) {
    if (started) return;
    var boot = document.getElementById('boot');
    var text = document.getElementById('boot-text');
    if (!boot || !text) return;
    var spinner = boot.querySelector('i');
    if (spinner) spinner.style.display = 'none';
    text.textContent = 'The app failed to load. Reload the page (Ctrl+Shift+R).';
    if (!boot.querySelector('button')) {
      var btn = document.createElement('button');
      btn.textContent = 'Reload';
      btn.style.cssText = 'margin-top:4px;padding:7px 16px;border-radius:99px;border:1px solid rgba(25,184,107,.5);background:rgba(25,184,107,.16);color:#F5F7FA;font:600 12px/1 system-ui,sans-serif;cursor:pointer;';
      btn.onclick = function () { location.reload(); };
      boot.appendChild(btn);
    }
    if (err) console.error('[Aurora] boot failed:', err);
  }
  Promise.resolve(_flutter.loader.load({
    config: {},
    onEntrypointLoaded: async function (engineInitializer) {
      try {
        var appRunner = await engineInitializer.initializeEngine({});
        await appRunner.runApp();
        started = true;
      } catch (err) {
        showBootError(err);
      }
    },
  })).catch(showBootError);
})();
