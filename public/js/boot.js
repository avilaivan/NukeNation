// Se carga antes de pintar: marca si la pantalla de carga ya se vio en esta sesión
// y si el dispositivo tiene mouse (para el cursor personalizado).
(function () {
  var d = document.documentElement;
  try { if (sessionStorage.getItem('nn-loader')) d.classList.add('loader-seen'); else sessionStorage.setItem('nn-loader', '1'); } catch (e) { d.classList.add('loader-seen'); }
  if (window.matchMedia && matchMedia('(pointer: fine)').matches && !matchMedia('(prefers-reduced-motion: reduce)').matches) d.classList.add('has-cursor');
}());
