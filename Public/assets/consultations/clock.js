// Measure elapsed time from the server's estimate. The database enforces
// the deadline even if the browser clock is wrong or the tab is suspended.
const clock = document.querySelector("[data-seconds]");
if (clock) {
  const dates = clock.closest(".dates");
  const warningSeconds = 3 * 60 * 60;
  const deadline = performance.now() + Number(clock.dataset.seconds) * 1000;
  function update() {
    const remaining = Math.max(0, Math.ceil((deadline - performance.now()) / 1000));
    dates?.classList.toggle("closing-soon", remaining > 0 && remaining <= warningSeconds);
    if (!remaining) {
      clock.textContent = "Consultation closed";
      document.querySelector("form button")?.setAttribute("disabled", "");
      // Only the index follows the next ballot. Numbered pages stay on their report.
      if (clock.dataset.index === "true") window.location.reload();
      else window.location.replace("/consultations/" + encodeURIComponent(clock.dataset.day));
      return;
    }
    const fields = [Math.floor(remaining / 3600), Math.floor(remaining / 60) % 60, remaining % 60];
    clock.textContent = fields.map(value => String(value).padStart(2, "0")).join(":") + " remaining";
    window.setTimeout(update, 1000);
  }
  update();
}
