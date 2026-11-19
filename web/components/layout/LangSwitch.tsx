import { LANGS, pagePath, type Lang, type Page } from "@/lib/i18n";

/** CS · SK · PL – the same page in another language. Plain links (full load), so <html lang> changes too. */
export function LangSwitch({ lang, page }: { lang: Lang; page: Page }) {
  return (
    <nav aria-label="Language" className="ml-auto flex gap-2.5 text-sm">
      {LANGS.map((l) => (
        <a
          key={l}
          href={pagePath(l, page)}
          hrefLang={l}
          lang={l}
          aria-current={l === lang ? "page" : undefined}
          className={
            l === lang
              ? "font-semibold text-on-brand underline underline-offset-4"
              : "text-on-brand no-underline opacity-75 hover:opacity-100"
          }
        >
          {l.toUpperCase()}
        </a>
      ))}
    </nav>
  );
}
