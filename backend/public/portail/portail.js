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
  var gb = document.getElementById('geo-btn');   // position GPS du téléphone : jamais envoyée sans action volontaire
  if (gb && 'geolocation' in navigator) {
    gb.hidden = false;
    gb.addEventListener('click', function () {
      var st = document.getElementById('geo-status'); st.textContent = 'Recherche de votre position…';
      navigator.geolocation.getCurrentPosition(function (p) {
        document.getElementById('latitude').value = p.coords.latitude.toFixed(6);
        document.getElementById('longitude').value = p.coords.longitude.toFixed(6);
        document.getElementById('accuracy_m').value = Math.round(p.coords.accuracy);
        st.textContent = 'Position enregistrée (précision environ ' + Math.round(p.coords.accuracy) + ' m).';
      }, function () { st.textContent = 'Position impossible à obtenir. Autorisez la localisation ou décrivez le lieu dans le repère ci-dessous.'; }, { enableHighAccuracy: true, timeout: 20000, maximumAge: 0 });
    });
  }
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('/portail/sw.js', { scope: '/portail/' }).catch(function () {});
})();
