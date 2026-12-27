// A mouse may inspect a designation in passing. A click pins it open.
// The native disclosure remains operable by touch and keyboard without this script.
document.querySelector(".hover-note")?.removeAttribute("hidden");

let previewOffice = null;
for (const office of document.querySelectorAll("details.office")) {
  office.addEventListener("pointerenter", (event) => {
    if (event.pointerType === "mouse" && !office.open) {
      previewOffice = office;
      office.open = true;
    }
  });
  office.addEventListener("pointerleave", () => {
    if (previewOffice !== office) return;
    office.open = false;
    previewOffice = null;
  });
  office.querySelector("summary").addEventListener("click", (event) => {
    if (previewOffice !== office) return;
    // Preserve the native keyboard toggle when the pointer rests on the title.
    if (event.detail > 0) event.preventDefault();
    previewOffice = null;
  });
}

// Hover does not move keyboard focus. Escape must still dismiss the preview.
document.addEventListener("keydown", (event) => {
  if (event.key !== "Escape") return;
  const office = previewOffice ?? event.target.closest("details.office");
  if (office) office.open = false;
  previewOffice = null;
});
