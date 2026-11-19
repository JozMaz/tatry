import "../globals.css";
import { Document } from "@/components/layout/Document";
import { LANGS, asLang } from "@/lib/i18n";

// /cs/, /sk/, /pl/ – built ahead (static export); any other first segment is a 404
export const dynamicParams = false;

export function generateStaticParams() {
  return LANGS.map((lang) => ({ lang }));
}

export default async function LangLayout({ children, params }: LayoutProps<"/[lang]">) {
  const lang = asLang((await params).lang);
  return <Document lang={lang}>{children}</Document>;
}
