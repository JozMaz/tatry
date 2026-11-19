import Image from "next/image";
import { LangSwitch } from "./LangSwitch";
import { UI, pagePath, type Lang, type Page } from "@/lib/i18n";

/** green header like in the e-mails: app icon, name, tagline, languages and the High Tatras skyline */
export function Header({ lang, page }: { lang: Lang; page: Page }) {
  const home = pagePath(lang, "about");
  return (
    <header className="overflow-hidden rounded-t-card bg-brand text-on-brand">
      <div className="flex items-center gap-3 px-4 pt-4 sm:px-6 sm:pt-5">
        <a href={home} className="shrink-0">
          <Image src="/taternik.png" alt="" width={44} height={44} preload className="block rounded-icon" />
        </a>
        <div>
          <a href={home} className="block text-2xl leading-tight font-bold text-on-brand no-underline">
            Taternik
          </a>
          <div className="hidden text-sm opacity-85 sm:block">{UI[lang].tagline}</div>
        </div>
        <LangSwitch lang={lang} page={page} />
      </div>
      <Image src="/skyline.png" alt="" width={1040} height={112} preload className="mt-3 block h-auto w-full" />
    </header>
  );
}
