// The gallery can be left before the first speech or while the 3D player loads.
(() => {
  const exit = document.getElementById("gallery-exit");
  if (!exit) return;
  exit.setAttribute("aria-keyshortcuts", "Escape");
  window.addEventListener("keydown", event => {
    if (event.key === "Escape" && !event.defaultPrevented && !event.repeat) exit.click();
  });
})();
