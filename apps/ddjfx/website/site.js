(() => {
  const supported = new Set(["en", "zh"]);
  const storageKey = "ddjfx-language";
  const buttons = document.querySelectorAll("[data-language-option]");
  const localized = document.querySelectorAll("[data-lang]");
  const localLinks = document.querySelectorAll("a[data-local-page]");
  const meta = document.querySelector('meta[name="description"]');

  let storedLanguage;
  try {
    storedLanguage = window.localStorage.getItem(storageKey);
  } catch {
    // Browser settings may prevent local storage.
  }
  const queryLanguage = new URLSearchParams(window.location.search).get("lang");
  const browserLanguage = /^zh(?:-|$)/i.test(navigator.language) ? "zh" : "en";
  const initialLanguage = [queryLanguage, storedLanguage, browserLanguage].find((value) => supported.has(value));

  function applyLanguage(language) {
    document.documentElement.lang = language === "zh" ? "zh-Hans" : "en";
    localized.forEach((element) => {
      element.hidden = element.dataset.lang !== language;
    });
    buttons.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.languageOption === language));
    });
    document.title = language === "zh" ? document.body.dataset.titleZh : document.body.dataset.titleEn;
    meta.content = language === "zh" ? document.body.dataset.descriptionZh : document.body.dataset.descriptionEn;

    localLinks.forEach((link) => {
      const target = new URL(link.href);
      target.searchParams.set("lang", language);
      link.href = target.href;
    });
    try {
      window.localStorage.setItem(storageKey, language);
    } catch {
      // Language switching still works within this page.
    }
  }

  buttons.forEach((button) => {
    button.addEventListener("click", () => {
      const language = button.dataset.languageOption;
      applyLanguage(language);
      const address = new URL(window.location.href);
      address.searchParams.set("lang", language);
      try {
        // Keep refreshes and copied links in the language the visitor chose.
        window.history.replaceState(null, "", address);
      } catch {
        // A browser may disallow changing the query on a local file.
      }
    });
  });
  applyLanguage(initialLanguage);
})();
