(() => {
  "use strict";

  // Keep the existing key so returning visitors retain their selection.
  const languageKey = "echopage-site-language";
  const options = document.querySelectorAll("[data-language-option]");
  const supported = new Set(["en", "zh"]);

  function initialLanguage() {
    const requested = new URLSearchParams(location.search).get("lang");
    if (supported.has(requested)) return requested;
    try {
      const saved = localStorage.getItem(languageKey);
      if (supported.has(saved)) return saved;
    } catch (_) {
      // Storage can be disabled or unavailable for local files.
    }
    return navigator.language.toLowerCase().startsWith("zh") ? "zh" : "en";
  }

  function applyLanguage(language) {
    if (!supported.has(language)) return;
    document.documentElement.lang = language === "zh" ? "zh-Hans" : "en";
    document.querySelectorAll("[data-lang]").forEach((element) => {
      element.hidden = element.dataset.lang !== language;
    });
    options.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.languageOption === language));
    });

    const page = document.body.dataset;
    document.title = language === "zh" ? page.titleZh : page.titleEn;
    const description = language === "zh" ? page.descriptionZh : page.descriptionEn;
    document.querySelector('meta[name="description"]').content = description;
    document.querySelector('meta[property="og:title"]').content = document.title;
    document.querySelector('meta[property="og:description"]').content = description;

    document.querySelectorAll("a[data-local-page]").forEach((link) => {
      const url = new URL(link.href);
      url.searchParams.set("lang", language);
      link.href = url.href;
    });
  }

  options.forEach((button) => {
    button.addEventListener("click", () => {
      const language = button.dataset.languageOption;
      applyLanguage(language);
      try {
        localStorage.setItem(languageKey, language);
      } catch (_) {
        // In-page switching and navigation work without persistent storage.
      }
      // An explicit language in a shared link should reflect a later switch.
      const url = new URL(location.href);
      if (url.searchParams.has("lang")) {
        url.searchParams.set("lang", language);
        try {
          history.replaceState(history.state, "", url.href);
        } catch (_) {
          // Some browsers restrict history changes for local files.
        }
      }
      closeMenu();
    });
  });
  applyLanguage(initialLanguage());

  const header = document.querySelector("[data-header]");
  const updateHeader = () => {
    header.classList.toggle(
      "is-scrolled",
      document.body.classList.contains("legal-page") || window.scrollY > 16,
    );
  };
  updateHeader();
  window.addEventListener("scroll", updateHeader, { passive: true });

  const menuButton = document.querySelector("[data-menu-button]");
  const navigation = document.querySelector("[data-nav]");
  function closeMenu() {
    menuButton.setAttribute("aria-expanded", "false");
    navigation.classList.remove("is-open");
  }

  menuButton.addEventListener("click", () => {
    const open = menuButton.getAttribute("aria-expanded") !== "true";
    menuButton.setAttribute("aria-expanded", String(open));
    navigation.classList.toggle("is-open", open);
  });
  navigation.querySelectorAll("a").forEach((link) => link.addEventListener("click", closeMenu));
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && navigation.classList.contains("is-open")) {
      closeMenu();
      menuButton.focus();
    }
  });
  document.addEventListener("click", (event) => {
    if (!header.contains(event.target)) closeMenu();
  });
  document.querySelectorAll("[data-current-year]").forEach((element) => {
    element.textContent = String(new Date().getFullYear());
  });
})();
