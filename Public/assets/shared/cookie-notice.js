// Remember only that the notice was handled, never which receipt was issued.
const noticeKey = "mua.cookieNoticeDismissed";
function noticeDismissed() {
  try {
    return sessionStorage.getItem(noticeKey) === "1";
  } catch {
    return false;
  }
}

function rememberDismissal() {
  try {
    sessionStorage.setItem(noticeKey, "1");
  } catch {
    // Closing the notice must still work when storage is blocked or full.
  }
}

const notice = document.getElementById("cookie-notice");
if (notice && !noticeDismissed()) {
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
      rememberDismissal();
      content.scrollTop = 0;
      text.focus({ preventScroll: true });
    });
  }

  const hide = () => {
    observer.disconnect();
    notice.hidden = true;
    document.documentElement.style.removeProperty("--notice-height");
  };
  const dismiss = () => {
    hide();
    rememberDismissal();
  };
  notice.querySelector("#dismiss-notice").addEventListener("click", dismiss);
  notice.addEventListener("keydown", (event) => {
    if (event.key === "Escape") dismiss();
  });
  // Back/forward navigation can restore an earlier page without rerunning this script.
  window.addEventListener("pageshow", (event) => {
    if (event.persisted && noticeDismissed()) hide();
  });
  notice.hidden = false;
  reserveSpace();
  observer.observe(notice);
}
