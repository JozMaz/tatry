import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, P } from "@/components/ui/typography";

export default function SupportCs() {
  return (
    <>
      <Lead>
        Napiš na <Mail />, ozveme se co nejdřív.
      </Lead>

      <H2>Časté otázky</H2>
      <H3>Potřebuju účet?</H3>
      <P>Ne. Appka funguje celá bez účtu. Účet jen zálohuje uložené trasy a synchronizuje je mezi zařízeními.</P>

      <H3>Jak smažu účet?</H3>
      <P>V appce: Nastavení → Účet → Smazat účet. Smaže se účet i trasy na serveru, v iPhonu trasy zůstanou.</P>

      <H3>Funguje appka bez signálu?</H3>
      <P>
        Cestičky, vrcholy, vrstevnice a reliéf jsou v appce vždy. Podkladovou mapu a satelit si stáhni předem v
        Nastavení → Offline mapy.
      </P>

      <H3>Našel jsem chybu v mapě</H3>
      <P>
        Napiš nám, kde to je a co je špatně, ideálně i s odkazem na zdroj. Data opravujeme jen podle ověřených zdrojů.
      </P>

      <H3>Jak změním jazyk appky?</H3>
      <P>
        V Nastavení iPhonu → Taternik → Jazyk. Appka je česky, slovensky a polsky. Názvy míst jsou vždy slovenské a
        polské.
      </P>

      <H3>Nechodí mi upozornění</H3>
      <P>
        Zkontroluj, že jsou zapnutá v appce (Nastavení → Upozornění) i v Nastavení iPhonu → Oznámení → Taternik.
        Upozornění chodí jen od 7 do 22 hodin.
      </P>
    </>
  );
}
