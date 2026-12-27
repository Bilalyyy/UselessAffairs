// Links stay visible without JavaScript. CSS handles the desktop layout.
const menuToggle = document.querySelector(".menu-toggle");
const primaryMenu = document.getElementById("primary");
if (menuToggle && primaryMenu) {
  menuToggle.hidden = false;
  menuToggle.addEventListener("click", () => {
    menuToggle.setAttribute("aria-expanded", String(menuToggle.getAttribute("aria-expanded") !== "true"));
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && menuToggle.getAttribute("aria-expanded") === "true") {
      menuToggle.setAttribute("aria-expanded", "false");
      menuToggle.focus();
    }
  });
  window.matchMedia("(max-width: 48rem)").addEventListener("change", (event) => {
    const inMenu = primaryMenu.contains(document.activeElement);
    menuToggle.setAttribute("aria-expanded", String(event.matches && inMenu));
    if (!event.matches && document.activeElement === menuToggle) {
      (primaryMenu.querySelector("[aria-current]") ?? primaryMenu.querySelector("a"))?.focus();
    }
  });
}
