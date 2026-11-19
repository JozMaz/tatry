import Link from "next/link";
import { PAGES, UI, pagePath, type Lang, type Page } from "@/lib/i18n";

/** links to the other pages in the same language, at the bottom of the card */
export function PageNav({ lang, page }: { lang: Lang; page: Page }) {
  return (
    <nav className="mt-6 flex flex-wrap gap-x-4.5 gap-y-2 text-[15px]">
      {PAGES.filter((p) => p !== page).map((p) => (
        <Link key={p} href={pagePath(lang, p)}>
          {UI[lang].titles[p]}
        </Link>
      ))}
    </nav>
  );
}
