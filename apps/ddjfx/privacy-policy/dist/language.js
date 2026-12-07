const languages = ["zh-hans", "en"];
const articles = languages.map((language) => document.getElementById(language));
const links = document.querySelectorAll(".languages a");
const skipLink = document.getElementById("skip-link");
const preferredLocale = navigator.languages?.[0] || navigator.language;
const preferredLanguage = preferredLocale.toLowerCase().startsWith("zh") ? "zh-hans" : "en";
let currentLanguage = preferredLanguage;

function updateLanguage() {
  const target = window.location.hash.slice(1).toLowerCase();
  const languageFromLink = languages.find(
    (language) => target === language || target.startsWith(`${language}-`),
  );

  currentLanguage = languageFromLink || (target ? currentLanguage : preferredLanguage);
  const chinese = currentLanguage === "zh-hans";
  document.documentElement.lang = chinese ? "zh-Hans" : "en";
  document.title = chinese ? "DDJFX 隐私政策" : "DDJFX Privacy Policy";
  skipLink.textContent = chinese ? "跳到政策正文" : "Skip to policy";

  for (const article of articles) {
    article.hidden = article.id !== currentLanguage;
  }

  for (const link of links) {
    if (link.hash === `#${currentLanguage}`) {
      link.setAttribute("aria-current", "page");
    } else {
      link.removeAttribute("aria-current");
    }
  }

  if (target === languageFromLink) {
    window.scrollTo(0, 0);
  } else if (languageFromLink) {
    document.getElementById(target)?.scrollIntoView();
  }
}

updateLanguage();
window.addEventListener("hashchange", updateLanguage);
