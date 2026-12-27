// This is satire. Keep the choice in the current document only.
const notice = document.getElementById("cookie-notice");
if (notice) {
  const actions = notice.querySelector(".refusal-actions");
  const content = notice.querySelector(".notice-content");
  const text = notice.querySelector("#notice-text");

  // Keep the footer and keyboard targets reachable as the notice changes size.
  const reserveSpace = () => {
    document.documentElement.style.setProperty("--notice-height", notice.offsetHeight + "px");
  };
  const observer = new ResizeObserver(reserveSpace);

  for (const button of actions.querySelectorAll("[data-receipt]")) {
    button.addEventListener("click", () => {
      notice.querySelector("#notice-title").textContent = "Certificate of refusal";
      text.textContent = button.dataset.receipt;
      actions.hidden = true;
      content.scrollTop = 0;
      text.focus({ preventScroll: true });
    });
  }

  const dismiss = () => {
    observer.disconnect();
    notice.hidden = true;
    document.documentElement.style.removeProperty("--notice-height");
  };
  notice.querySelector("#dismiss-notice").addEventListener("click", dismiss);
  notice.addEventListener("keydown", (event) => {
    if (event.key === "Escape") dismiss();
  });
  notice.hidden = false;
  reserveSpace();
  observer.observe(notice);
}
