import type { Metadata } from "next";
import { LANGS, UI, pagePath, type Lang, type Page } from "./i18n";
import { SITE_URL } from "./site";

/** title, description and the language versions of a page */
export function pageMetadata(lang: Lang, page: Page): Metadata {
  const ui = UI[lang];
  return {
    metadataBase: new URL(SITE_URL),
    title: page === "about" ? "Taternik" : `${ui.titles[page]} – Taternik`,
    description: ui.tagline,
    alternates: {
      canonical: pagePath(lang, page),
      languages: Object.fromEntries(LANGS.map((l) => [l, pagePath(l, page)])),
    },
  };
}
