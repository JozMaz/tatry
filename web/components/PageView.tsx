import { SiteFrame } from "@/components/layout/SiteFrame";
import { CONTENT } from "@/content";
import type { Lang, Page } from "@/lib/i18n";

/** a whole page: the frame with the page's text in the given language */
export function PageView({ lang, page }: { lang: Lang; page: Page }) {
  const Content = CONTENT[page][lang];
  return (
    <SiteFrame lang={lang} page={page}>
      <Content />
    </SiteFrame>
  );
}
