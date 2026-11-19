// Amélioration progressive : le portail fonctionne sans ce fichier. Aucune donnée personnelle n'est stockée ici.
(function () {
  'use strict';
  if ('speechSynthesis' in window) {   // guidage audio d'un seul toucher
    document.querySelectorAll('[data-speak]').forEach(function (b) {
      b.hidden = false;
      b.addEventListener('click', function () {
        var el = document.getElementById(b.getAttribute('data-speak'));
        if (!el) return;
        window.speechSynthesis.cancel();
        var u = new SpeechSynthesisUtterance(el.textContent.trim()); u.lang = 'fr-FR'; window.speechSynthesis.speak(u);
      });
    });
  }
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('/portail/sw.js', { scope: '/portail/' }).catch(function () {});
})();
