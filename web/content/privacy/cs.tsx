import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, List, P } from "@/components/ui/typography";
import { CONTROLLER_NAME } from "@/lib/site";

export default function PrivacyCs() {
  return (
    <>
      <Lead>
        Taternik funguje i bez účtu. Nepoužívá reklamu, analytiku ani sledování. Poloha zůstává v iPhonu. Na náš server
        jde jen to, co potřebuje účet a upozornění, která si sám zapneš.
      </Lead>

      <H2>Kdo za zpracování odpovídá</H2>
      <P>
        Správcem osobních údajů je {CONTROLLER_NAME}, autor appky Taternik. Kontakt: <Mail />.
      </P>

      <H2>Co zpracováváme a proč</H2>
      <H3>Bez účtu</H3>
      <P>
        Appka k nám nic neposílá. Trasy, nastavení a stažené mapy jsou jen v iPhonu. Poloha slouží jen k zobrazení na
        mapě a nikam se neposílá.
      </P>

      <H3>Účet (nepovinný)</H3>
      <P>Účet slouží k záloze a synchronizaci uložených tras mezi zařízeními. Ukládáme:</P>
      <List>
        <li>e-mail (u přihlášení přes Apple ten, který Apple předá, často skrytou adresu),</li>
        <li>heslo jen jako bezpečný otisk (scrypt), pokud se registruješ e-mailem,</li>
        <li>
          identifikátor účtu u Applu nebo Googlu, u Applu i token, který potřebujeme ke zrušení přihlášení při smazání
          účtu,
        </li>
        <li>uložené trasy: název, body trasy a nastavení trasy,</li>
        <li>přihlášení na zařízeních: jen otisk přihlašovacího tokenu, čas vytvoření a posledního použití.</li>
      </List>
      <P>
        Jména, fotky ani polohu mimo uložené trasy neukládáme. Právní základ: plnění smlouvy, tedy poskytnutí účtu, o
        který žádáš (čl. 6 odst. 1 písm. b) GDPR).
      </P>

      <H3>E-maily</H3>
      <P>
        Při registraci e-mailem a při obnově hesla pošleme e-mail s 6místným kódem. Kód ukládáme jen jako otisk a platí
        15 minut. Jiné e-maily (novinky, reklamu) neposíláme.
      </P>

      <H3>Upozornění (nepovinná, bez účtu)</H3>
      <P>
        Když si zapneš upozornění na laviny nebo uzávěry, uložíme adresu iPhonu pro upozornění od Applu (push token),
        jazyk a vybraná témata. Nejsou spojené s účtem. Když všechna upozornění vypneš, adresa se smaže. Právní základ:
        poskytnutí služby, o kterou žádáš (čl. 6 odst. 1 písm. b) GDPR).
      </P>

      <H3>Provoz a ochrana před zneužitím</H3>
      <P>
        Server vidí IP adresu každého požadavku a používá ji k omezení počtu pokusů o přihlášení. Provozní záznamy (čas,
        adresa požadavku, chyby) uchovává Cloudflare nejvýš 7 dní. Právní základ: oprávněný zájem na bezpečném provozu
        (čl. 6 odst. 1 písm. f) GDPR).
      </P>

      <H2>Služby, ke kterým se appka připojuje přímo</H2>
      <P>
        Mapové podklady, lavinové předpovědi a fotky stahuje appka přímo od jejich poskytovatelů. Ti přitom vidí IP
        adresu iPhonu, stejně jako u každé webové stránky. Nic dalšího jim appka neposílá.
      </P>
      <List>
        <li>OpenFreeMap (podkladová mapa) a Amazon Web Services (Terrain Tiles, přehledový reliéf),</li>
        <li>ZBGIS – Úrad geodézie, kartografie a katastra SR a Geoportal GUGiK (satelitní mapa, ortofoto),</li>
        <li>Stredisko lavínovej prevencie HZS a TOPR (soubory na avalanche.report) – lavinové předpovědi,</li>
        <li>Wikimedia Commons (fotky míst),</li>
        <li>Apple a Google, pokud se přes ně přihlásíš.</li>
      </List>

      <H2>Kdo pro nás data zpracovává</H2>
      <List>
        <li>Cloudflare, Inc. – server a databáze. Databáze je uložená v EU.</li>
        <li>Resend, Inc. (USA) – odesílání e-mailů s kódy.</li>
        <li>Apple (Apple Push Notification service) – doručení upozornění.</li>
      </List>
      <P>
        Pokud se data předávají mimo EU, děje se tak na základě standardních smluvních doložek Evropské komise nebo
        rámce EU–US Data Privacy Framework.
      </P>

      <H2>Jak dlouho data uchováváme</H2>
      <List>
        <li>
          Účet a trasy: dokud účet nesmažeš. Smazaná trasa zůstane do smazání účtu jen jako záznam bez obsahu, aby se
          smazání promítlo i do tvých dalších zařízení.
        </li>
        <li>Kódy z e-mailu: 15 minut.</li>
        <li>
          Adresa pro upozornění: dokud upozornění nevypneš nebo ji Apple neoznačí za neplatnou (třeba po smazání appky).
        </li>
        <li>Provozní záznamy: nejvýš 7 dní. Záloha databáze: nejvýš 30 dní.</li>
      </List>

      <H2>Smazání účtu</H2>
      <P>
        V appce: Nastavení → Účet → Smazat účet. Účet, trasy a přihlášení se ze serveru smažou hned a u Applu se zruší i
        přihlášení do appky. Trasy v iPhonu zůstanou. Ze zálohy databáze zmizí nejpozději za 30 dní. Účet ti smažeme i
        na žádost poslanou e-mailem.
      </P>

      <H2>Tvoje práva</H2>
      <P>
        Máš právo na přístup ke svým údajům, na jejich opravu, výmaz, omezení zpracování a přenositelnost a právo vznést
        námitku. Stačí napsat na <Mail />. Můžeš také podat stížnost u dozorového úřadu: v Česku u Úřadu pro ochranu
        osobních údajů (uoou.gov.cz), na Slovensku u Úradu na ochranu osobných údajov SR (dataprotection.gov.sk), v
        Polsku u Prezesa Urzędu Ochrony Danych Osobowych (uodo.gov.pl).
      </P>

      <H2>Změny</H2>
      <P>Aktuální znění je vždy na této stránce.</P>
    </>
  );
}
