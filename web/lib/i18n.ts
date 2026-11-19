import { notFound } from "next/navigation";

export const LANGS = ["cs", "sk", "pl"] as const;
export type Lang = (typeof LANGS)[number];

/** the pages of the site; the app links to them (ios/Tatry/Views/SettingsView.swift) */
export const PAGES = ["about", "privacy", "terms", "support"] as const;
export type Page = (typeof PAGES)[number];

export function isLang(value: string): value is Lang {
  return (LANGS as readonly string[]).includes(value);
}

/** the language from the URL – anything else is a 404 */
export function asLang(value: string): Lang {
  if (!isLang(value)) notFound();
  return value;
}

/** /cs/, /sk/privacy/, /pl/support/ … */
export function pagePath(lang: Lang, page: Page): string {
  return page === "about" ? `/${lang}/` : `/${lang}/${page}/`;
}

interface Texts {
  tagline: string;
  titles: Record<Page, string>;
  effective: string;
}

export const UI: Record<Lang, Texts> = {
  cs: {
    tagline: "Mapa, trasy a bezpečnost v Tatrách",
    titles: { about: "O appce", privacy: "Ochrana osobních údajů", terms: "Podmínky použití", support: "Podpora" },
    effective: "Platí od",
  },
  sk: {
    tagline: "Mapa, trasy a bezpečnosť v Tatrách",
    titles: { about: "O aplikácii", privacy: "Ochrana osobných údajov", terms: "Podmienky používania", support: "Podpora" },
    effective: "Platí od",
  },
  pl: {
    tagline: "Mapa, szlaki i bezpieczeństwo w Tatrach",
    titles: { about: "O aplikacji", privacy: "Polityka prywatności", terms: "Warunki korzystania", support: "Pomoc" },
    effective: "Obowiązuje od",
  },
};
