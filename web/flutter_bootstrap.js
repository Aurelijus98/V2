{{flutter_js}}
{{flutter_build_config}}

(function () {
  var started = false;
  function hideBoot() {
    started = true;
    var boot = document.getElementById('boot');
    if (boot) {
      boot.classList.add('gone');
      setTimeout(function () { boot.remove(); }, 700);
    }
  }
  function showBootError(err) {
    if (started) return;
    var boot = document.getElementById('boot');
    var text = document.getElementById('boot-text');
    if (!boot || !text) return;
    var spinner = boot.querySelector('i');
    if (spinner) spinner.style.display = 'none';
    text.textContent = 'Nepavyko užkrauti programos. Perkraukite puslapį (Ctrl+Shift+R).';
    if (!boot.querySelector('button')) {
      var btn = document.createElement('button');
      btn.textContent = 'Perkrauti';
      btn.style.cssText = 'margin-top:4px;padding:7px 16px;border-radius:99px;border:1px solid rgba(255,198,92,.45);background:rgba(255,198,92,.14);color:#F5F7FA;font:600 12px/1 system-ui,sans-serif;cursor:pointer;';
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
        hideBoot();
      } catch (err) {
        showBootError(err);
      }
    },
  })).catch(showBootError);
})();
