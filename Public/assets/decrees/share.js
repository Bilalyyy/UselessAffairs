(() => {
  // The bookmark resolves the public canonical path without search parameters or hearing anchors.
  const bookmark = document.getElementById("decree-link");
  const url = bookmark.href;
  const text = document.querySelector(".decree h1").textContent.replace(/\s+/g, " ").trim();
  const copy = document.getElementById("copy-decree");
  const status = copy.querySelector("span");
  const share = document.getElementById("share-decree");
  const panel = document.getElementById("share-options");
  const links = panel.querySelector(".share-links");
  const field = document.getElementById("share-url");
  let useNativeShare = Boolean(navigator.share);
  let reset;

  function showOptions(open) {
    if (open && !links.childElementCount) {
      const link = encodeURIComponent(url);
      const question = encodeURIComponent(text);
      const destinations = [
        ["Email", `mailto:?subject=${question}&body=${link}`],
        ["WhatsApp", `https://wa.me/?text=${question}%20${link}`],
        ["Telegram", `https://t.me/share/url?url=${link}&text=${question}`],
        ["Facebook", `https://www.facebook.com/sharer/sharer.php?u=${link}`],
        ["X", `https://twitter.com/intent/tweet?url=${link}&text=${question}`],
        ["LinkedIn", `https://www.linkedin.com/sharing/share-offsite/?url=${link}`],
      ];
      for (const [label, href] of destinations) {
        const anchor = document.createElement("a");
        anchor.textContent = label;
        anchor.href = href;
        if (href.startsWith("https:")) anchor.target = "_blank";
        anchor.rel = "noopener noreferrer";
        links.append(anchor);
      }
      field.value = url;
    }
    panel.hidden = !open;
    if (!open) status.textContent = "Copy link";
    if (!useNativeShare) share.setAttribute("aria-expanded", String(open));
  }

  share.addEventListener("click", async () => {
    if (!useNativeShare) return showOptions(panel.hidden);
    // Manual copying may have opened the panel even when native sharing works.
    if (!panel.hidden) showOptions(false);
    const data = { title: document.title, text, url };
    try {
      if (!navigator.canShare || navigator.canShare(data)) {
        await navigator.share(data);
        return;
      }
    } catch (error) {
      // Dismissing the system picker is an explicit choice to stop.
      if (error?.name === "AbortError") return;
    }
    useNativeShare = false;
    showOptions(true);
  });

  copy.addEventListener("click", async () => {
    clearTimeout(reset);
    try {
      await navigator.clipboard.writeText(url);
      status.textContent = "Link copied";
    } catch {
      showOptions(true);
      field.focus();
      field.select();
      status.textContent = "Copy below";
    }
    reset = setTimeout(() => { status.textContent = "Copy link"; }, 2500);
  });

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && !panel.hidden && (event.target === share || panel.contains(event.target))) {
      showOptions(false);
      share.focus();
    }
  });

  bookmark.hidden = true;
  copy.hidden = share.hidden = false;
  if (!useNativeShare) showOptions(false);
})();
