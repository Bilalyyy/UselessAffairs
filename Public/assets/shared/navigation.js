const masthead = document.querySelector(".masthead");

// Links stay visible without JavaScript. CSS handles the desktop layout.
const menuToggle = document.querySelector(".menu-toggle");
const primaryMenu = document.getElementById("primary");
if (masthead && menuToggle && primaryMenu) {
  menuToggle.hidden = false;
  const expanded = () => menuToggle.getAttribute("aria-expanded") === "true";
  const setExpanded = (value) => menuToggle.setAttribute("aria-expanded", String(value));
  menuToggle.addEventListener("click", () => {
    setExpanded(!expanded());
  });
  // Once the user returns to the page, keep the sticky header compact.
  const closeOutside = (event) => {
    if (expanded() && !masthead.contains(event.target)) setExpanded(false);
  };
  document.addEventListener("focusin", closeOutside);
  document.addEventListener("click", closeOutside);
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && expanded()) {
      event.preventDefault();
      setExpanded(false);
      menuToggle.focus();
    }
  });
  window.matchMedia("(max-width: 48rem)").addEventListener("change", (event) => {
    const inMenu = primaryMenu.contains(document.activeElement);
    setExpanded(event.matches && inMenu);
    if (!event.matches && document.activeElement === menuToggle) {
      (primaryMenu.querySelector("[aria-current]") ?? primaryMenu.querySelector("a"))?.focus();
    }
  });
}

if (masthead) {
  // Fragment navigation can precede the first observer callback. Measure once
  // after the mobile menu has collapsed, then track changes as the header wraps.
  const measure = () => {
    document.documentElement.style.setProperty("--masthead-height", masthead.offsetHeight + "px");
  };
  measure();
  if ("ResizeObserver" in window) new ResizeObserver(measure).observe(masthead);
}
