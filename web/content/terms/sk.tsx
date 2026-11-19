import { Mail } from "@/components/ui/Mail";
import { H2, Lead, List, P } from "@/components/ui/typography";

export default function TermsSk() {
  return (
    <>
      <Lead>
        Taternik je pomôcka na plánovanie a orientáciu v Tatrách. Nenahrádza vlastný úsudok, skúsenosti, oficiálne
        informácie ani pozornosť v teréne.
      </Lead>

      <H2>Aplikácia</H2>
      <P>Aplikácia je zadarmo a používaš ju na vlastnú zodpovednosť.</P>

      <H2>Údaje v aplikácii</H2>
      <List>
        <li>
          Cesty, názvy, uzávery a ďalšie údaje pochádzajú z OpenStreetMap a z oficiálnych zdrojov (Správa TANAP,
          Tatrzański Park Narodowy, ZBGIS, GUGiK). Overujeme ich, ale môžu byť neúplné, nepresné alebo zastarané. Terén
          aj značenie sa menia.
        </li>
        <li>Čas chôdze je odhad podľa normy DIN 33466, bez prestávok.</li>
        <li>Obtiažnosť T1–T6 je orientačná. Cesta bez štítku nemusí byť ľahká.</li>
        <li>
          Lavínová vrstva je len orientačná pomôcka odvodená z predpovede. Rozhoduje oficiálna lavínová predpoveď HZS a
          TOPR a posúdenie terénu na mieste.
        </li>
        <li>
          Keď sa údaje v aplikácii líšia od značenia v teréne alebo od informácií národného parku či záchranárov, platí
          značenie a ich informácie.
        </li>
      </List>

      <H2>Pravidlá v národných parkoch</H2>
      <P>
        V TANAP-e aj TPN sa smie chodiť len po značených chodníkoch. Neznačené a horolezecké chodníky aplikácia ukazuje
        kvôli úplnosti. Vstup na ne je len s horským vodcom alebo pre horolezcov podľa pravidiel parku. Na slovenskej
        strane sú vysokohorské chodníky v zime uzavreté. Dodržiavaj návštevný poriadok parku.
      </P>

      <H2>V núdzi</H2>
      <P>
        Volaj 112, na Slovensku Horskú záchrannú službu 18 300, v Poľsku TOPR 985 alebo +48 601 100 300. V horách nemusí
        byť signál a batéria sa vybije, preto maj so sebou aj papierovú mapu.
      </P>

      <H2>Účet</H2>
      <P>
        Účet je nepovinný a môžeš ho kedykoľvek zmazať v aplikácii. Keď ho niekto zneužíva, napríklad na hromadné
        automatické požiadavky, môžeme ho zrušiť.
      </P>

      <H2>Zodpovednosť</H2>
      <P>
        V rozsahu, ktorý dovoľuje zákon, nezodpovedáme za škodu vzniknutú používaním aplikácie alebo nepresnosťou údajov.
        Práva, ktoré ti dáva zákon, napríklad ako spotrebiteľovi, tým nie sú dotknuté.
      </P>

      <H2>Zdroje údajov</H2>
      <P>
        Zdroje a licencie údajov sú v aplikácii v Nastaveniach → Zdroje a licencie. Kontakt: <Mail />.
      </P>
    </>
  );
}
