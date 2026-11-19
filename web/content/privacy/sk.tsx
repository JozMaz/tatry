import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, List, P } from "@/components/ui/typography";
import { CONTROLLER_NAME } from "@/lib/site";

export default function PrivacySk() {
  return (
    <>
      <Lead>
        Taternik funguje aj bez účtu. Nepoužíva reklamu, analytiku ani sledovanie. Poloha zostáva v iPhone. Na náš
        server ide len to, čo potrebuje účet a upozornenia, ktoré si sám zapneš.
      </Lead>

      <H2>Kto zodpovedá za spracúvanie</H2>
      <P>
        Prevádzkovateľom osobných údajov je {CONTROLLER_NAME}, autor aplikácie Taternik. Kontakt: <Mail />.
      </P>

      <H2>Čo spracúvame a prečo</H2>
      <H3>Bez účtu</H3>
      <P>
        Aplikácia nám nič neposiela. Trasy, nastavenia a stiahnuté mapy sú len v iPhone. Poloha slúži len na zobrazenie
        na mape a nikam sa neposiela.
      </P>

      <H3>Účet (nepovinný)</H3>
      <P>Účet slúži na zálohu a synchronizáciu uložených trás medzi zariadeniami. Ukladáme:</P>
      <List>
        <li>e-mail (pri prihlásení cez Apple ten, ktorý Apple odovzdá, často skrytú adresu),</li>
        <li>heslo len ako bezpečný odtlačok (scrypt), ak sa registruješ e-mailom,</li>
        <li>
          identifikátor účtu u Applu alebo Googlu, pri Apple aj token, ktorý potrebujeme na zrušenie prihlásenia pri
          zmazaní účtu,
        </li>
        <li>uložené trasy: názov, body trasy a nastavenia trasy,</li>
        <li>prihlásenia na zariadeniach: len odtlačok prihlasovacieho tokenu, čas vytvorenia a posledného použitia.</li>
      </List>
      <P>
        Mená, fotky ani polohu mimo uložených trás neukladáme. Právny základ: plnenie zmluvy, teda poskytnutie účtu, o
        ktorý žiadaš (čl. 6 ods. 1 písm. b) GDPR).
      </P>

      <H3>E-maily</H3>
      <P>
        Pri registrácii e-mailom a pri obnove hesla pošleme e-mail so 6-miestnym kódom. Kód ukladáme len ako odtlačok a
        platí 15 minút. Iné e-maily (novinky, reklamu) neposielame.
      </P>

      <H3>Upozornenia (nepovinné, bez účtu)</H3>
      <P>
        Keď si zapneš upozornenia na lavíny alebo uzávery, uložíme adresu iPhonu pre upozornenia od Applu (push token),
        jazyk a vybrané témy. Nie sú spojené s účtom. Keď všetky upozornenia vypneš, adresa sa zmaže. Právny základ:
        poskytnutie služby, o ktorú žiadaš (čl. 6 ods. 1 písm. b) GDPR).
      </P>

      <H3>Prevádzka a ochrana pred zneužitím</H3>
      <P>
        Server vidí IP adresu každej požiadavky a používa ju na obmedzenie počtu pokusov o prihlásenie. Prevádzkové
        záznamy (čas, adresa požiadavky, chyby) uchováva Cloudflare najviac 7 dní. Právny základ: oprávnený záujem na
        bezpečnej prevádzke (čl. 6 ods. 1 písm. f) GDPR).
      </P>

      <H2>Služby, ku ktorým sa aplikácia pripája priamo</H2>
      <P>
        Mapové podklady, lavínové predpovede a fotky sťahuje aplikácia priamo od ich poskytovateľov. Tí pritom vidia IP
        adresu iPhonu, rovnako ako pri každej webovej stránke. Nič ďalšie im aplikácia neposiela.
      </P>
      <List>
        <li>OpenFreeMap (podkladová mapa) a Amazon Web Services (Terrain Tiles, prehľadový reliéf),</li>
        <li>ZBGIS – Úrad geodézie, kartografie a katastra SR a Geoportal GUGiK (satelitná mapa, ortofoto),</li>
        <li>Stredisko lavínovej prevencie HZS a TOPR (súbory na avalanche.report) – lavínové predpovede,</li>
        <li>Wikimedia Commons (fotky miest),</li>
        <li>Apple a Google, ak sa cez ne prihlásiš.</li>
      </List>

      <H2>Kto pre nás spracúva údaje</H2>
      <List>
        <li>Cloudflare, Inc. – server a databáza. Databáza je uložená v EÚ.</li>
        <li>Resend, Inc. (USA) – posielanie e-mailov s kódmi.</li>
        <li>Apple (Apple Push Notification service) – doručenie upozornení.</li>
      </List>
      <P>
        Ak sa údaje prenášajú mimo EÚ, deje sa tak na základe štandardných zmluvných doložiek Európskej komisie alebo
        rámca EU–US Data Privacy Framework.
      </P>

      <H2>Ako dlho údaje uchovávame</H2>
      <List>
        <li>
          Účet a trasy: kým účet nezmažeš. Zmazaná trasa zostane do zmazania účtu len ako záznam bez obsahu, aby sa
          zmazanie prejavilo aj na tvojich ďalších zariadeniach.
        </li>
        <li>Kódy z e-mailu: 15 minút.</li>
        <li>
          Adresa pre upozornenia: kým upozornenia nevypneš alebo ju Apple neoznačí za neplatnú (napríklad po zmazaní
          aplikácie).
        </li>
        <li>Prevádzkové záznamy: najviac 7 dní. Záloha databázy: najviac 30 dní.</li>
      </List>

      <H2>Zmazanie účtu</H2>
      <P>
        V aplikácii: Nastavenia → Účet → Zmazať účet. Účet, trasy a prihlásenia sa zo servera zmažú hneď a u Applu sa
        zruší aj prihlásenie do aplikácie. Trasy v iPhone zostanú. Zo zálohy databázy zmiznú najneskôr o 30 dní. Účet ti
        zmažeme aj na žiadosť poslanú e-mailom.
      </P>

      <H2>Tvoje práva</H2>
      <P>
        Máš právo na prístup k svojim údajom, na ich opravu, vymazanie, obmedzenie spracúvania a prenosnosť a právo
        namietať. Stačí napísať na <Mail />. Môžeš tiež podať sťažnosť dozornému orgánu: na Slovensku Úradu na ochranu
        osobných údajov SR (dataprotection.gov.sk), v Česku Úřadu pro ochranu osobních údajů (uoou.gov.cz), v Poľsku
        Prezesovi Urzędu Ochrony Danych Osobowych (uodo.gov.pl).
      </P>

      <H2>Zmeny</H2>
      <P>Aktuálne znenie je vždy na tejto stránke.</P>
    </>
  );
}
