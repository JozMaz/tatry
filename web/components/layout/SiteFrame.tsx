import type { ReactNode } from "react";
import { Emergency } from "@/components/Emergency";
import { Footer } from "./Footer";
import { Header } from "./Header";
import { PageNav } from "./PageNav";
import { UI, type Lang, type Page } from "@/lib/i18n";
import { EFFECTIVE } from "@/lib/site";

/** the card every page sits in: header, title, (emergency numbers), content, (date), links, footer */
export function SiteFrame({ lang, page, children }: { lang: Lang; page: Page; children: ReactNode }) {
  const ui = UI[lang];
  const legal = page === "privacy" || page === "terms";
  return (
    <div className="mx-auto max-w-page px-4 pt-6 pb-12">
      <Header lang={lang} page={page} />
      <main className="rounded-b-card bg-card px-4 pt-1 pb-6 sm:px-6 sm:pt-2 sm:pb-7">
        <h1 className="mt-5 mb-2 text-2xl leading-tight font-bold sm:text-3xl">
          {page === "about" ? ui.tagline : ui.titles[page]}
        </h1>
        {(page === "about" || page === "support") && <Emergency lang={lang} />}
        {children}
        {legal && (
          <p className="mt-6 text-sm text-muted">
            {ui.effective} {EFFECTIVE[lang]}.
          </p>
        )}
        <PageNav lang={lang} page={page} />
      </main>
      <Footer />
    </div>
  );
}
