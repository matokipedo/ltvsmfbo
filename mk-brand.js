/* Matokipedo branding footer: shared snippet for every Matokipedo site (v1.0.0).
   Usage: put matokipedo.jpg next to this file and add, in <head>:
     <script defer src="mk-brand.js?v=1.0.0" data-target=".vfoot"> (closing script tag)
   data-target = CSS selector of the footer(s) to sign (default ".vfoot, footer"). The line is added once inside
   each match and re-added if the page re-renders. It inherits the footer's own colour, so it follows each
   site's light / dark / warm themes automatically. */
(function () {
  var me = document.currentScript, sel = (me && me.getAttribute('data-target')) || '.vfoot, footer';
  var img = 'matokipedo.jpg'; try { img = new URL('matokipedo.jpg', (me && me.src) || location.href).href; } catch (e) {}
  var css = '.mk-brand{display:flex;align-items:center;justify-content:center;gap:8px;margin-top:8px;font-size:12px;line-height:1.3;color:inherit;opacity:.85}' +
    '.mk-brand img{width:20px;height:20px;border-radius:4px;object-fit:cover;flex:none}' +
    '.mk-brand a{color:inherit;text-decoration:none}.mk-brand a:hover{text-decoration:underline}';
  function addStyle() { if (document.getElementById('mk-brand-css')) return; var s = document.createElement('style'); s.id = 'mk-brand-css'; s.textContent = css; document.head.appendChild(s); }
  function sign() {
    var list = document.querySelectorAll(sel);
    for (var i = 0; i < list.length; i++) {
      var f = list[i]; if (f.querySelector('.mk-brand') || f.closest('.mk-brand')) continue;
      var d = document.createElement('div'); d.className = 'mk-brand';
      var a = document.createElement('a'); a.href = 'https://github.com/matokipedo'; a.target = '_blank'; a.rel = 'noopener';
      var im = document.createElement('img'); im.src = img; im.alt = ''; im.width = 20; im.height = 20; im.loading = 'lazy';
      a.appendChild(im); a.appendChild(document.createTextNode('Live infrastructure monitoring by Matokipedo'));
      a.style.display = 'inline-flex'; a.style.alignItems = 'center'; a.style.gap = '8px';
      d.appendChild(a); f.appendChild(d);
    }
  }
  function start() { addStyle(); sign(); var t; new MutationObserver(function () { clearTimeout(t); t = setTimeout(sign, 30); }).observe(document.body, { childList: true, subtree: true }); }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
})();
