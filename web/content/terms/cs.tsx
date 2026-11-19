import { Mail } from "@/components/ui/Mail";
import { H2, Lead, List, P } from "@/components/ui/typography";

export default function TermsCs() {
  return (
    <>
      <Lead>
        Taternik je pomůcka pro plánování a orientaci v Tatrách. Nenahrazuje vlastní úsudek, zkušenosti, oficiální
        informace ani pozornost v terénu.
      </Lead>

      <H2>Appka</H2>
      <P>Appka je zdarma a používáš ji na vlastní odpovědnost.</P>

      <H2>Data v appce</H2>
      <List>
        <li>
          Cesty, názvy, uzávěry a další údaje pocházejí z OpenStreetMap a z oficiálních zdrojů (Správa TANAP,
          Tatrzański Park Narodowy, ZBGIS, GUGiK). Ověřujeme je, ale můžou být neúplné, nepřesné nebo zastaralé. Terén i
          značení se mění.
        </li>
        <li>Čas chůze je odhad podle normy DIN 33466, bez přestávek.</li>
        <li>Obtížnost T1–T6 je orientační. Cesta bez štítku nemusí být lehká.</li>
        <li>
          Lavinová vrstva je jen orientační vodítko odvozené z předpovědi. Rozhoduje oficiální lavinová předpověď HZS a
          TOPR a posouzení terénu na místě.
        </li>
        <li>
          Když se údaje v appce liší od značení v terénu nebo od informací národního parku či záchranářů, platí značení a
          jejich informace.
        </li>
      </List>

      <H2>Pravidla v národních parcích</H2>
      <P>
        V TANAPu i TPN se smí chodit jen po značených chodnících. Neznačené a horolezecké cestičky appka ukazuje kvůli
        úplnosti. Vstup na ně je jen s horským vůdcem nebo pro horolezce podle pravidel parku. Na slovenské straně jsou
        vysokohorské chodníky v zimě uzavřené. Dodržuj návštěvní řád parku.
      </P>

      <H2>V nouzi</H2>
      <P>
        Volej 112, na Slovensku Horskou záchrannou službu 18 300, v Polsku TOPR 985 nebo +48 601 100 300. V horách
        nemusí být signál a baterie se vybije, proto měj s sebou i papírovou mapu.
      </P>

      <H2>Účet</H2>
      <P>
        Účet je nepovinný a můžeš ho kdykoli smazat v appce. Když ho někdo zneužívá, třeba k hromadným automatickým
        požadavkům, můžeme ho zrušit.
      </P>

      <H2>Odpovědnost</H2>
      <P>
        V rozsahu, který dovoluje zákon, neodpovídáme za škodu vzniklou použitím appky nebo nepřesností dat. Práva, která
        ti dává zákon, například jako spotřebiteli, tím nejsou dotčena.
      </P>

      <H2>Zdroje dat</H2>
      <P>
        Zdroje a licence dat jsou v appce v Nastavení → Zdroje a licence. Kontakt: <Mail />.
      </P>
    </>
  );
}
