(() => {
  const preference = "trafx-language";
  const controls = document.querySelectorAll("[data-language-option]");
  const query = new URLSearchParams(location.search).get("lang");
  const browser = navigator.language.toLowerCase().startsWith("zh") ? "zh" : "en";
  let saved;
  try {
    saved = localStorage.getItem(preference);
  } catch {
    // Navigation links carry the language even without browser storage.
  }

  function show(language) {
    document.documentElement.lang = language === "zh" ? "zh-Hans" : "en";
    document.title = document.body.getAttribute("data-title-" + language);
    document.querySelector('meta[name="description"]').content =
      document.body.getAttribute("data-description-" + language);
    document.querySelectorAll("[data-lang]").forEach((block) => {
      block.hidden = block.dataset.lang !== language;
    });
    controls.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.languageOption === language));
    });
    document.querySelectorAll("a[data-local-page]").forEach((link) => {
      const url = new URL(link.href);
      url.searchParams.set("lang", language);
      link.setAttribute("href", url.pathname.split("/").pop() + url.search + url.hash);
    });
    try {
      localStorage.setItem(preference, language);
    } catch {
      // Private browsing may disable storage.
    }
  }

  controls.forEach((button) => {
    button.addEventListener("click", () => {
      const language = button.dataset.languageOption;
      show(language);
      const url = new URL(location.href);
      url.searchParams.set("lang", language);
      try {
        history.replaceState(null, "", url);
      } catch {
        // Some browsers restrict history changes for local files.
      }
    });
  });
  show([query, saved, browser].find((language) => language === "en" || language === "zh"));
})();
