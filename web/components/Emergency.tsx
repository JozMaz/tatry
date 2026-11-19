import type { ReactNode } from "react";
import { Tel } from "@/components/ui/Tel";
import type { Lang } from "@/lib/i18n";

const TEXT: Record<Lang, ReactNode> = {
  cs: (
    <>
      <strong>V nouzi volej 112</strong>, na Slovensku Horskou záchrannou službu <Tel number="18 300" />, v Polsku
      TOPR <Tel number="985" /> nebo <Tel number="+48 601 100 300" />. Přes tuto stránku ani e-mail se pomoc přivolat
      nedá.
    </>
  ),
  sk: (
    <>
      <strong>V núdzi volaj 112</strong>, na Slovensku Horskú záchrannú službu <Tel number="18 300" />, v Poľsku
      TOPR <Tel number="985" /> alebo <Tel number="+48 601 100 300" />. Cez túto stránku ani e-mail sa pomoc privolať
      nedá.
    </>
  ),
  pl: (
    <>
      <strong>W nagłym wypadku dzwoń pod 112</strong>, w Polsku do TOPR <Tel number="985" /> lub{" "}
      <Tel number="+48 601 100 300" />, na Słowacji do Horskej záchrannej služby <Tel number="18 300" />. Przez tę
      stronę ani e-mail nie da się wezwać pomocy.
    </>
  ),
};

/** emergency numbers – on the about and support pages, so nobody writes to us instead of calling */
export function Emergency({ lang }: { lang: Lang }) {
  return <div className="my-4 rounded-callout border-l-4 border-sos-line bg-sos px-3.5 py-3">{TEXT[lang]}</div>;
}
