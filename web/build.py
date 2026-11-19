"""Build the website taternik.app (static pages) into web/public/.

Pages in Czech, Slovak and Polish: /{lang}/ (about the app), /{lang}/privacy/ (privacy policy),
/{lang}/terms/ (terms of use), /{lang}/support/ (support). "/" is the Czech page and switches to
Slovak or Polish by the browser's language. The app links to these addresses (SettingsView), so
the paths must not change. The look follows the e-mails (backend/src/mail.ts): green header,
app icon, the High Tatras skyline (backend/public/mail).

Usage: python3 -I web/build.py   (then deploy, see web/README.md)
"""
import html
import os
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "public")
MAIL_IMAGES = os.path.join(HERE, "..", "backend", "public", "mail")

# who runs the app (the controller under GDPR) – keep in sync with App Store Connect
NAME = "Jozue Dan Mazur"
EMAIL = "podpora@taternik.app"
# date the privacy policy and the terms apply from – change with every change of their text
EFFECTIVE = {"cs": "19. 11. 2026", "sk": "19. 11. 2026", "pl": "19.11.2026"}

LANGS = ["cs", "sk", "pl"]
PAGES = ["", "privacy", "terms", "support"]

UI = {
    "cs": {"tagline": "Mapa, trasy a bezpečnost v Tatrách", "": "O appce", "privacy": "Ochrana osobních údajů",
           "terms": "Podmínky použití", "support": "Podpora", "langname": "Česky", "effective": "Platí od"},
    "sk": {"tagline": "Mapa, trasy a bezpečnosť v Tatrách", "": "O aplikácii", "privacy": "Ochrana osobných údajov",
           "terms": "Podmienky používania", "support": "Podpora", "langname": "Slovensky", "effective": "Platí od"},
    "pl": {"tagline": "Mapa, szlaki i bezpieczeństwo w Tatrach", "": "O aplikacji", "privacy": "Polityka prywatności",
           "terms": "Warunki korzystania", "support": "Pomoc", "langname": "Polski", "effective": "Obowiązuje od"},
}

EMERGENCY = {
    "cs": "<strong>V nouzi volej 112</strong>, na Slovensku Horskou záchrannou službu <a href=\"tel:18300\">18 300</a>, "
          "v Polsku TOPR <a href=\"tel:985\">985</a> nebo <a href=\"tel:+48601100300\">+48 601 100 300</a>. "
          "Přes tuto stránku ani e-mail se pomoc přivolat nedá.",
    "sk": "<strong>V núdzi volaj 112</strong>, na Slovensku Horskú záchrannú službu <a href=\"tel:18300\">18 300</a>, "
          "v Poľsku TOPR <a href=\"tel:985\">985</a> alebo <a href=\"tel:+48601100300\">+48 601 100 300</a>. "
          "Cez túto stránku ani e-mail sa pomoc privolať nedá.",
    "pl": "<strong>W nagłym wypadku dzwoń pod 112</strong>, w Polsku do TOPR <a href=\"tel:985\">985</a> lub "
          "<a href=\"tel:+48601100300\">+48 601 100 300</a>, na Słowacji do Horskej záchrannej služby "
          "<a href=\"tel:18300\">18 300</a>. Przez tę stronę ani e-mail nie da się wezwać pomocy.",
}

# --- page texts (HTML fragments; {EMAIL}, {NAME}, {DATE}, {L} = language are filled in) -----------------

ABOUT = {
    "cs": """
<p class="lead">Podrobná mapa celých Tater, slovenské i polské strany. Pomůcka pro plánování túr a orientaci, ne hra.</p>
<ul>
<li>Vlastní mapa s reliéfem a vrstevnicemi z LIDARu, značené i neznačené chodníky, vrcholy, sedla, plesa a chaty.</li>
<li>Plánovač tras s délkou, převýšením a časem chůze.</li>
<li>Offline mapy pro místa bez signálu.</li>
<li>Lavinové předpovědi Strediska lavínovej prevencie HZS a TOPR a zimní uzávěry chodníků.</li>
<li>Telefony na záchranáře a horské chaty, ověřené na oficiálních stránkách.</li>
</ul>
<p>Appka je pro iPhone, česky, slovensky a polsky. Účet není potřeba. <strong>Brzy v App Store.</strong></p>
""",
    "sk": """
<p class="lead">Podrobná mapa celých Tatier, slovenskej aj poľskej strany. Pomôcka na plánovanie túr a orientáciu, nie hra.</p>
<ul>
<li>Vlastná mapa s reliéfom a vrstevnicami z LIDARu, značené aj neznačené chodníky, vrcholy, sedlá, plesá a chaty.</li>
<li>Plánovač trás s dĺžkou, prevýšením a časom chôdze.</li>
<li>Offline mapy pre miesta bez signálu.</li>
<li>Lavínové predpovede Strediska lavínovej prevencie HZS a TOPR a zimné uzávery chodníkov.</li>
<li>Telefóny na záchranárov a horské chaty, overené na oficiálnych stránkach.</li>
</ul>
<p>Aplikácia je pre iPhone, po slovensky, česky a poľsky. Účet nie je potrebný. <strong>Čoskoro v App Store.</strong></p>
""",
    "pl": """
<p class="lead">Szczegółowa mapa całych Tatr, po polskiej i słowackiej stronie. Pomoc w planowaniu wycieczek i orientacji, a nie gra.</p>
<ul>
<li>Własna mapa z rzeźbą terenu i poziomicami z LIDAR-u, szlaki znakowane i ścieżki nieznakowane, szczyty, przełęcze, stawy i schroniska.</li>
<li>Planer tras z długością, przewyższeniem i czasem przejścia.</li>
<li>Mapy offline na miejsca bez zasięgu.</li>
<li>Komunikaty lawinowe TOPR i Strediska lavínovej prevencie HZS oraz zimowe zamknięcia szlaków.</li>
<li>Telefony do ratowników i schronisk, sprawdzone na oficjalnych stronach.</li>
</ul>
<p>Aplikacja jest na iPhone’a, po polsku, słowacku i czesku. Konto nie jest potrzebne. <strong>Wkrótce w App Store.</strong></p>
""",
}

PRIVACY = {
    "cs": """
<p class="lead">Taternik funguje i bez účtu. Nepoužívá reklamu, analytiku ani sledování. Poloha zůstává v iPhonu. Na náš server jde jen to, co potřebuje účet a upozornění, která si sám zapneš.</p>

<h2>Kdo za zpracování odpovídá</h2>
<p>Správcem osobních údajů je {NAME}, autor appky Taternik. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>

<h2>Co zpracováváme a proč</h2>
<h3>Bez účtu</h3>
<p>Appka k nám nic neposílá. Trasy, nastavení a stažené mapy jsou jen v iPhonu. Poloha slouží jen k zobrazení na mapě a nikam se neposílá.</p>

<h3>Účet (nepovinný)</h3>
<p>Účet slouží k záloze a synchronizaci uložených tras mezi zařízeními. Ukládáme:</p>
<ul>
<li>e-mail (u přihlášení přes Apple ten, který Apple předá, často skrytou adresu),</li>
<li>heslo jen jako bezpečný otisk (scrypt), pokud se registruješ e-mailem,</li>
<li>identifikátor účtu u Applu nebo Googlu, u Applu i token, který potřebujeme ke zrušení přihlášení při smazání účtu,</li>
<li>uložené trasy: název, body trasy a nastavení trasy,</li>
<li>přihlášení na zařízeních: jen otisk přihlašovacího tokenu, čas vytvoření a posledního použití.</li>
</ul>
<p>Jména, fotky ani polohu mimo uložené trasy neukládáme. Právní základ: plnění smlouvy, tedy poskytnutí účtu, o který žádáš (čl. 6 odst. 1 písm. b) GDPR).</p>

<h3>E-maily</h3>
<p>Při registraci e-mailem a při obnově hesla pošleme e-mail s 6místným kódem. Kód ukládáme jen jako otisk a platí 15 minut. Jiné e-maily (novinky, reklamu) neposíláme.</p>

<h3>Upozornění (nepovinná, bez účtu)</h3>
<p>Když si zapneš upozornění na laviny nebo uzávěry, uložíme adresu iPhonu pro upozornění od Applu (push token), jazyk a vybraná témata. Nejsou spojené s účtem. Když všechna upozornění vypneš, adresa se smaže. Právní základ: poskytnutí služby, o kterou žádáš (čl. 6 odst. 1 písm. b) GDPR).</p>

<h3>Provoz a ochrana před zneužitím</h3>
<p>Server vidí IP adresu každého požadavku a používá ji k omezení počtu pokusů o přihlášení. Provozní záznamy (čas, adresa požadavku, chyby) uchovává Cloudflare nejvýš 7 dní. Právní základ: oprávněný zájem na bezpečném provozu (čl. 6 odst. 1 písm. f) GDPR).</p>

<h2>Služby, ke kterým se appka připojuje přímo</h2>
<p>Mapové podklady, lavinové předpovědi a fotky stahuje appka přímo od jejich poskytovatelů. Ti přitom vidí IP adresu iPhonu, stejně jako u každé webové stránky. Nic dalšího jim appka neposílá.</p>
<ul>
<li>OpenFreeMap (podkladová mapa) a Amazon Web Services (Terrain Tiles, přehledový reliéf),</li>
<li>ZBGIS – Úrad geodézie, kartografie a katastra SR a Geoportal GUGiK (satelitní mapa, ortofoto),</li>
<li>Stredisko lavínovej prevencie HZS a TOPR (soubory na avalanche.report) – lavinové předpovědi,</li>
<li>Wikimedia Commons (fotky míst),</li>
<li>Apple a Google, pokud se přes ně přihlásíš.</li>
</ul>

<h2>Kdo pro nás data zpracovává</h2>
<ul>
<li>Cloudflare, Inc. – server a databáze. Databáze je uložená v EU.</li>
<li>Resend, Inc. (USA) – odesílání e-mailů s kódy.</li>
<li>Apple (Apple Push Notification service) – doručení upozornění.</li>
</ul>
<p>Pokud se data předávají mimo EU, děje se tak na základě standardních smluvních doložek Evropské komise nebo rámce EU–US Data Privacy Framework.</p>

<h2>Jak dlouho data uchováváme</h2>
<ul>
<li>Účet a trasy: dokud účet nesmažeš. Smazaná trasa zůstane do smazání účtu jen jako záznam bez obsahu, aby se smazání promítlo i do tvých dalších zařízení.</li>
<li>Kódy z e-mailu: 15 minut.</li>
<li>Adresa pro upozornění: dokud upozornění nevypneš nebo ji Apple neoznačí za neplatnou (třeba po smazání appky).</li>
<li>Provozní záznamy: nejvýš 7 dní. Záloha databáze: nejvýš 30 dní.</li>
</ul>

<h2>Smazání účtu</h2>
<p>V appce: Nastavení → Účet → Smazat účet. Účet, trasy a přihlášení se ze serveru smažou hned a u Applu se zruší i přihlášení do appky. Trasy v iPhonu zůstanou. Ze zálohy databáze zmizí nejpozději za 30 dní. Účet ti smažeme i na žádost poslanou e-mailem.</p>

<h2>Tvoje práva</h2>
<p>Máš právo na přístup ke svým údajům, na jejich opravu, výmaz, omezení zpracování a přenositelnost a právo vznést námitku. Stačí napsat na <a href="mailto:{EMAIL}">{EMAIL}</a>. Můžeš také podat stížnost u dozorového úřadu: v Česku u Úřadu pro ochranu osobních údajů (uoou.gov.cz), na Slovensku u Úradu na ochranu osobných údajov SR (dataprotection.gov.sk), v Polsku u Prezesa Urzędu Ochrony Danych Osobowych (uodo.gov.pl).</p>

<h2>Změny</h2>
<p>Aktuální znění je vždy na této stránce.</p>
""",
    "sk": """
<p class="lead">Taternik funguje aj bez účtu. Nepoužíva reklamu, analytiku ani sledovanie. Poloha zostáva v iPhone. Na náš server ide len to, čo potrebuje účet a upozornenia, ktoré si sám zapneš.</p>

<h2>Kto zodpovedá za spracúvanie</h2>
<p>Prevádzkovateľom osobných údajov je {NAME}, autor aplikácie Taternik. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>

<h2>Čo spracúvame a prečo</h2>
<h3>Bez účtu</h3>
<p>Aplikácia nám nič neposiela. Trasy, nastavenia a stiahnuté mapy sú len v iPhone. Poloha slúži len na zobrazenie na mape a nikam sa neposiela.</p>

<h3>Účet (nepovinný)</h3>
<p>Účet slúži na zálohu a synchronizáciu uložených trás medzi zariadeniami. Ukladáme:</p>
<ul>
<li>e-mail (pri prihlásení cez Apple ten, ktorý Apple odovzdá, často skrytú adresu),</li>
<li>heslo len ako bezpečný odtlačok (scrypt), ak sa registruješ e-mailom,</li>
<li>identifikátor účtu u Applu alebo Googlu, pri Apple aj token, ktorý potrebujeme na zrušenie prihlásenia pri zmazaní účtu,</li>
<li>uložené trasy: názov, body trasy a nastavenia trasy,</li>
<li>prihlásenia na zariadeniach: len odtlačok prihlasovacieho tokenu, čas vytvorenia a posledného použitia.</li>
</ul>
<p>Mená, fotky ani polohu mimo uložených trás neukladáme. Právny základ: plnenie zmluvy, teda poskytnutie účtu, o ktorý žiadaš (čl. 6 ods. 1 písm. b) GDPR).</p>

<h3>E-maily</h3>
<p>Pri registrácii e-mailom a pri obnove hesla pošleme e-mail so 6-miestnym kódom. Kód ukladáme len ako odtlačok a platí 15 minút. Iné e-maily (novinky, reklamu) neposielame.</p>

<h3>Upozornenia (nepovinné, bez účtu)</h3>
<p>Keď si zapneš upozornenia na lavíny alebo uzávery, uložíme adresu iPhonu pre upozornenia od Applu (push token), jazyk a vybrané témy. Nie sú spojené s účtom. Keď všetky upozornenia vypneš, adresa sa zmaže. Právny základ: poskytnutie služby, o ktorú žiadaš (čl. 6 ods. 1 písm. b) GDPR).</p>

<h3>Prevádzka a ochrana pred zneužitím</h3>
<p>Server vidí IP adresu každej požiadavky a používa ju na obmedzenie počtu pokusov o prihlásenie. Prevádzkové záznamy (čas, adresa požiadavky, chyby) uchováva Cloudflare najviac 7 dní. Právny základ: oprávnený záujem na bezpečnej prevádzke (čl. 6 ods. 1 písm. f) GDPR).</p>

<h2>Služby, ku ktorým sa aplikácia pripája priamo</h2>
<p>Mapové podklady, lavínové predpovede a fotky sťahuje aplikácia priamo od ich poskytovateľov. Tí pritom vidia IP adresu iPhonu, rovnako ako pri každej webovej stránke. Nič ďalšie im aplikácia neposiela.</p>
<ul>
<li>OpenFreeMap (podkladová mapa) a Amazon Web Services (Terrain Tiles, prehľadový reliéf),</li>
<li>ZBGIS – Úrad geodézie, kartografie a katastra SR a Geoportal GUGiK (satelitná mapa, ortofoto),</li>
<li>Stredisko lavínovej prevencie HZS a TOPR (súbory na avalanche.report) – lavínové predpovede,</li>
<li>Wikimedia Commons (fotky miest),</li>
<li>Apple a Google, ak sa cez ne prihlásiš.</li>
</ul>

<h2>Kto pre nás spracúva údaje</h2>
<ul>
<li>Cloudflare, Inc. – server a databáza. Databáza je uložená v EÚ.</li>
<li>Resend, Inc. (USA) – posielanie e-mailov s kódmi.</li>
<li>Apple (Apple Push Notification service) – doručenie upozornení.</li>
</ul>
<p>Ak sa údaje prenášajú mimo EÚ, deje sa tak na základe štandardných zmluvných doložiek Európskej komisie alebo rámca EU–US Data Privacy Framework.</p>

<h2>Ako dlho údaje uchovávame</h2>
<ul>
<li>Účet a trasy: kým účet nezmažeš. Zmazaná trasa zostane do zmazania účtu len ako záznam bez obsahu, aby sa zmazanie prejavilo aj na tvojich ďalších zariadeniach.</li>
<li>Kódy z e-mailu: 15 minút.</li>
<li>Adresa pre upozornenia: kým upozornenia nevypneš alebo ju Apple neoznačí za neplatnú (napríklad po zmazaní aplikácie).</li>
<li>Prevádzkové záznamy: najviac 7 dní. Záloha databázy: najviac 30 dní.</li>
</ul>

<h2>Zmazanie účtu</h2>
<p>V aplikácii: Nastavenia → Účet → Zmazať účet. Účet, trasy a prihlásenia sa zo servera zmažú hneď a u Applu sa zruší aj prihlásenie do aplikácie. Trasy v iPhone zostanú. Zo zálohy databázy zmiznú najneskôr o 30 dní. Účet ti zmažeme aj na žiadosť poslanú e-mailom.</p>

<h2>Tvoje práva</h2>
<p>Máš právo na prístup k svojim údajom, na ich opravu, vymazanie, obmedzenie spracúvania a prenosnosť a právo namietať. Stačí napísať na <a href="mailto:{EMAIL}">{EMAIL}</a>. Môžeš tiež podať sťažnosť dozornému orgánu: na Slovensku Úradu na ochranu osobných údajov SR (dataprotection.gov.sk), v Česku Úřadu pro ochranu osobních údajů (uoou.gov.cz), v Poľsku Prezesovi Urzędu Ochrony Danych Osobowych (uodo.gov.pl).</p>

<h2>Zmeny</h2>
<p>Aktuálne znenie je vždy na tejto stránke.</p>
""",
    "pl": """
<p class="lead">Taternik działa także bez konta. Nie używa reklam, analityki ani śledzenia. Lokalizacja zostaje w iPhonie. Na nasz serwer trafia tylko to, czego wymaga konto i powiadomienia, które sam włączysz.</p>

<h2>Kto odpowiada za przetwarzanie</h2>
<p>Administratorem danych osobowych jest {NAME}, autor aplikacji Taternik. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>

<h2>Co przetwarzamy i dlaczego</h2>
<h3>Bez konta</h3>
<p>Aplikacja nic do nas nie wysyła. Trasy, ustawienia i pobrane mapy są tylko w iPhonie. Lokalizacja służy wyłącznie do pokazania pozycji na mapie i nigdzie nie jest wysyłana.</p>

<h3>Konto (opcjonalne)</h3>
<p>Konto służy do kopii zapasowej i synchronizacji zapisanych tras między urządzeniami. Przechowujemy:</p>
<ul>
<li>adres e-mail (przy logowaniu przez Apple ten, który przekaże Apple, często ukryty adres),</li>
<li>hasło wyłącznie jako bezpieczny skrót (scrypt), jeśli rejestrujesz się e-mailem,</li>
<li>identyfikator konta Apple lub Google, w przypadku Apple także token potrzebny do cofnięcia logowania przy usunięciu konta,</li>
<li>zapisane trasy: nazwę, punkty trasy i jej ustawienia,</li>
<li>logowania na urządzeniach: tylko skrót tokenu logowania, czas utworzenia i ostatniego użycia.</li>
</ul>
<p>Nie przechowujemy imion, zdjęć ani lokalizacji poza zapisanymi trasami. Podstawa prawna: wykonanie umowy, czyli udostępnienie konta, o które prosisz (art. 6 ust. 1 lit. b RODO).</p>

<h3>E-maile</h3>
<p>Przy rejestracji e-mailem i przy zmianie hasła wysyłamy wiadomość z 6-cyfrowym kodem. Kod przechowujemy tylko jako skrót i jest ważny 15 minut. Innych wiadomości (newsletterów, reklam) nie wysyłamy.</p>

<h3>Powiadomienia (opcjonalne, bez konta)</h3>
<p>Gdy włączysz powiadomienia o lawinach lub zamknięciach szlaków, zapiszemy adres iPhone’a do powiadomień od Apple (push token), język i wybrane tematy. Nie są powiązane z kontem. Gdy wyłączysz wszystkie powiadomienia, adres zostanie usunięty. Podstawa prawna: świadczenie usługi, o którą prosisz (art. 6 ust. 1 lit. b RODO).</p>

<h3>Działanie serwera i ochrona przed nadużyciami</h3>
<p>Serwer widzi adres IP każdego żądania i używa go do ograniczania liczby prób logowania. Logi techniczne (czas, adres żądania, błędy) Cloudflare przechowuje najwyżej 7 dni. Podstawa prawna: prawnie uzasadniony interes w bezpiecznym działaniu usługi (art. 6 ust. 1 lit. f RODO).</p>

<h2>Usługi, z którymi aplikacja łączy się bezpośrednio</h2>
<p>Podkłady mapowe, komunikaty lawinowe i zdjęcia aplikacja pobiera bezpośrednio od ich dostawców. Widzą oni przy tym adres IP iPhone’a, tak jak przy każdej stronie internetowej. Nic więcej aplikacja im nie wysyła.</p>
<ul>
<li>OpenFreeMap (podkład mapy) i Amazon Web Services (Terrain Tiles, ogólna rzeźba terenu),</li>
<li>ZBGIS – Úrad geodézie, kartografie a katastra SR i Geoportal GUGiK (mapa satelitarna, ortofotomapa),</li>
<li>TOPR (pliki na avalanche.report) i Stredisko lavínovej prevencie HZS – komunikaty lawinowe,</li>
<li>Wikimedia Commons (zdjęcia miejsc),</li>
<li>Apple i Google, jeśli logujesz się przez nie.</li>
</ul>

<h2>Kto przetwarza dane w naszym imieniu</h2>
<ul>
<li>Cloudflare, Inc. – serwer i baza danych. Baza danych jest przechowywana w UE.</li>
<li>Resend, Inc. (USA) – wysyłanie wiadomości z kodami.</li>
<li>Apple (Apple Push Notification service) – dostarczanie powiadomień.</li>
</ul>
<p>Jeśli dane są przekazywane poza UE, odbywa się to na podstawie standardowych klauzul umownych Komisji Europejskiej lub ram EU–US Data Privacy Framework.</p>

<h2>Jak długo przechowujemy dane</h2>
<ul>
<li>Konto i trasy: do usunięcia konta. Usunięta trasa pozostaje do usunięcia konta tylko jako wpis bez treści, aby usunięcie dotarło też do Twoich innych urządzeń.</li>
<li>Kody z e-maili: 15 minut.</li>
<li>Adres do powiadomień: dopóki nie wyłączysz powiadomień albo Apple nie uzna go za nieważny (np. po usunięciu aplikacji).</li>
<li>Logi techniczne: najwyżej 7 dni. Kopia zapasowa bazy danych: najwyżej 30 dni.</li>
</ul>

<h2>Usunięcie konta</h2>
<p>W aplikacji: Ustawienia → Konto → Usuń konto. Konto, trasy i logowania zostaną od razu usunięte z serwera, a w Apple zostanie też cofnięte logowanie do aplikacji. Trasy w iPhonie zostaną. Z kopii zapasowej bazy danych znikną najpóźniej po 30 dniach. Konto usuniemy też na prośbę wysłaną e-mailem.</p>

<h2>Twoje prawa</h2>
<p>Masz prawo dostępu do swoich danych, ich sprostowania, usunięcia, ograniczenia przetwarzania i przenoszenia oraz prawo sprzeciwu. Wystarczy napisać na <a href="mailto:{EMAIL}">{EMAIL}</a>. Możesz też złożyć skargę do organu nadzorczego: w Polsce do Prezesa Urzędu Ochrony Danych Osobowych (uodo.gov.pl), na Słowacji do Úradu na ochranu osobných údajov SR (dataprotection.gov.sk), w Czechach do Úřadu pro ochranu osobních údajů (uoou.gov.cz).</p>

<h2>Zmiany</h2>
<p>Aktualna wersja jest zawsze na tej stronie.</p>
""",
}

TERMS = {
    "cs": """
<p class="lead">Taternik je pomůcka pro plánování a orientaci v Tatrách. Nenahrazuje vlastní úsudek, zkušenosti, oficiální informace ani pozornost v terénu.</p>

<h2>Appka</h2>
<p>Appka je zdarma a používáš ji na vlastní odpovědnost.</p>

<h2>Data v appce</h2>
<ul>
<li>Cesty, názvy, uzávěry a další údaje pocházejí z OpenStreetMap a z oficiálních zdrojů (Správa TANAP, Tatrzański Park Narodowy, ZBGIS, GUGiK). Ověřujeme je, ale můžou být neúplné, nepřesné nebo zastaralé. Terén i značení se mění.</li>
<li>Čas chůze je odhad podle normy DIN 33466, bez přestávek.</li>
<li>Obtížnost T1–T6 je orientační. Cesta bez štítku nemusí být lehká.</li>
<li>Lavinová vrstva je jen orientační vodítko odvozené z předpovědi. Rozhoduje oficiální lavinová předpověď HZS a TOPR a posouzení terénu na místě.</li>
<li>Když se údaje v appce liší od značení v terénu nebo od informací národního parku či záchranářů, platí značení a jejich informace.</li>
</ul>

<h2>Pravidla v národních parcích</h2>
<p>V TANAPu i TPN se smí chodit jen po značených chodnících. Neznačené a horolezecké cestičky appka ukazuje kvůli úplnosti. Vstup na ně je jen s horským vůdcem nebo pro horolezce podle pravidel parku. Na slovenské straně jsou vysokohorské chodníky v zimě uzavřené. Dodržuj návštěvní řád parku.</p>

<h2>V nouzi</h2>
<p>Volej 112, na Slovensku Horskou záchrannou službu 18 300, v Polsku TOPR 985 nebo +48 601 100 300. V horách nemusí být signál a baterie se vybije, proto měj s sebou i papírovou mapu.</p>

<h2>Účet</h2>
<p>Účet je nepovinný a můžeš ho kdykoli smazat v appce. Když ho někdo zneužívá, třeba k hromadným automatickým požadavkům, můžeme ho zrušit.</p>

<h2>Odpovědnost</h2>
<p>V rozsahu, který dovoluje zákon, neodpovídáme za škodu vzniklou použitím appky nebo nepřesností dat. Práva, která ti dává zákon, například jako spotřebiteli, tím nejsou dotčena.</p>

<h2>Zdroje dat</h2>
<p>Zdroje a licence dat jsou v appce v Nastavení → Zdroje a licence. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>
""",
    "sk": """
<p class="lead">Taternik je pomôcka na plánovanie a orientáciu v Tatrách. Nenahrádza vlastný úsudok, skúsenosti, oficiálne informácie ani pozornosť v teréne.</p>

<h2>Aplikácia</h2>
<p>Aplikácia je zadarmo a používaš ju na vlastnú zodpovednosť.</p>

<h2>Údaje v aplikácii</h2>
<ul>
<li>Cesty, názvy, uzávery a ďalšie údaje pochádzajú z OpenStreetMap a z oficiálnych zdrojov (Správa TANAP, Tatrzański Park Narodowy, ZBGIS, GUGiK). Overujeme ich, ale môžu byť neúplné, nepresné alebo zastarané. Terén aj značenie sa menia.</li>
<li>Čas chôdze je odhad podľa normy DIN 33466, bez prestávok.</li>
<li>Obtiažnosť T1–T6 je orientačná. Cesta bez štítku nemusí byť ľahká.</li>
<li>Lavínová vrstva je len orientačná pomôcka odvodená z predpovede. Rozhoduje oficiálna lavínová predpoveď HZS a TOPR a posúdenie terénu na mieste.</li>
<li>Keď sa údaje v aplikácii líšia od značenia v teréne alebo od informácií národného parku či záchranárov, platí značenie a ich informácie.</li>
</ul>

<h2>Pravidlá v národných parkoch</h2>
<p>V TANAP-e aj TPN sa smie chodiť len po značených chodníkoch. Neznačené a horolezecké chodníky aplikácia ukazuje kvôli úplnosti. Vstup na ne je len s horským vodcom alebo pre horolezcov podľa pravidiel parku. Na slovenskej strane sú vysokohorské chodníky v zime uzavreté. Dodržiavaj návštevný poriadok parku.</p>

<h2>V núdzi</h2>
<p>Volaj 112, na Slovensku Horskú záchrannú službu 18 300, v Poľsku TOPR 985 alebo +48 601 100 300. V horách nemusí byť signál a batéria sa vybije, preto maj so sebou aj papierovú mapu.</p>

<h2>Účet</h2>
<p>Účet je nepovinný a môžeš ho kedykoľvek zmazať v aplikácii. Keď ho niekto zneužíva, napríklad na hromadné automatické požiadavky, môžeme ho zrušiť.</p>

<h2>Zodpovednosť</h2>
<p>V rozsahu, ktorý dovoľuje zákon, nezodpovedáme za škodu vzniknutú používaním aplikácie alebo nepresnosťou údajov. Práva, ktoré ti dáva zákon, napríklad ako spotrebiteľovi, tým nie sú dotknuté.</p>

<h2>Zdroje údajov</h2>
<p>Zdroje a licencie údajov sú v aplikácii v Nastaveniach → Zdroje a licencie. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>
""",
    "pl": """
<p class="lead">Taternik to pomoc w planowaniu i orientacji w Tatrach. Nie zastępuje własnego osądu, doświadczenia, oficjalnych informacji ani uwagi w terenie.</p>

<h2>Aplikacja</h2>
<p>Aplikacja jest bezpłatna i korzystasz z niej na własną odpowiedzialność.</p>

<h2>Dane w aplikacji</h2>
<ul>
<li>Szlaki, nazwy, zamknięcia i inne dane pochodzą z OpenStreetMap i ze źródeł oficjalnych (Tatrzański Park Narodowy, Správa TANAP, GUGiK, ZBGIS). Sprawdzamy je, ale mogą być niepełne, niedokładne lub nieaktualne. Teren i oznakowanie się zmieniają.</li>
<li>Czas przejścia to szacunek według normy DIN 33466, bez przerw.</li>
<li>Trudność T1–T6 jest orientacyjna. Ścieżka bez oznaczenia nie musi być łatwa.</li>
<li>Warstwa lawinowa to tylko orientacyjna wskazówka wyprowadzona z prognozy. Decyduje oficjalny komunikat lawinowy TOPR i HZS oraz ocena terenu na miejscu.</li>
<li>Gdy dane w aplikacji różnią się od oznakowania w terenie albo od informacji parku narodowego lub ratowników, obowiązuje oznakowanie i ich informacje.</li>
</ul>

<h2>Zasady w parkach narodowych</h2>
<p>W TPN i TANAP wolno chodzić tylko szlakami znakowanymi. Ścieżki nieznakowane i taternickie aplikacja pokazuje dla kompletności. Wejście na nie jest dozwolone tylko z przewodnikiem lub dla taterników zgodnie z zasadami parku. Szlaki wysokogórskie po słowackiej stronie są zimą zamknięte. Przestrzegaj regulaminu parku.</p>

<h2>W nagłym wypadku</h2>
<p>Dzwoń pod 112, w Polsku do TOPR 985 lub +48 601 100 300, na Słowacji do Horskej záchrannej služby 18 300. W górach może nie być zasięgu, a bateria się rozładuje, dlatego miej ze sobą także papierową mapę.</p>

<h2>Konto</h2>
<p>Konto jest opcjonalne i możesz je w każdej chwili usunąć w aplikacji. Jeśli ktoś je nadużywa, na przykład do masowych automatycznych zapytań, możemy je zablokować.</p>

<h2>Odpowiedzialność</h2>
<p>W zakresie dozwolonym przez prawo nie odpowiadamy za szkody wynikłe z korzystania z aplikacji lub z niedokładności danych. Nie ogranicza to praw, które przysługują Ci z mocy prawa, na przykład jako konsumentowi.</p>

<h2>Źródła danych</h2>
<p>Źródła i licencje danych są w aplikacji w Ustawieniach → Źródła i licencje. Kontakt: <a href="mailto:{EMAIL}">{EMAIL}</a>.</p>
""",
}

SUPPORT = {
    "cs": """
<p class="lead">Napiš na <a href="mailto:{EMAIL}">{EMAIL}</a>, ozveme se co nejdřív.</p>

<h2>Časté otázky</h2>
<h3>Potřebuju účet?</h3>
<p>Ne. Appka funguje celá bez účtu. Účet jen zálohuje uložené trasy a synchronizuje je mezi zařízeními.</p>
<h3>Jak smažu účet?</h3>
<p>V appce: Nastavení → Účet → Smazat účet. Smaže se účet i trasy na serveru, v iPhonu trasy zůstanou.</p>
<h3>Funguje appka bez signálu?</h3>
<p>Cestičky, vrcholy, vrstevnice a reliéf jsou v appce vždy. Podkladovou mapu a satelit si stáhni předem v Nastavení → Offline mapy.</p>
<h3>Našel jsem chybu v mapě</h3>
<p>Napiš nám, kde to je a co je špatně, ideálně i s odkazem na zdroj. Data opravujeme jen podle ověřených zdrojů.</p>
<h3>Jak změním jazyk appky?</h3>
<p>V Nastavení iPhonu → Taternik → Jazyk. Appka je česky, slovensky a polsky. Názvy míst jsou vždy slovenské a polské.</p>
<h3>Nechodí mi upozornění</h3>
<p>Zkontroluj, že jsou zapnutá v appce (Nastavení → Upozornění) i v Nastavení iPhonu → Oznámení → Taternik. Upozornění chodí jen od 7 do 22 hodin.</p>
""",
    "sk": """
<p class="lead">Napíš na <a href="mailto:{EMAIL}">{EMAIL}</a>, ozveme sa čo najskôr.</p>

<h2>Časté otázky</h2>
<h3>Potrebujem účet?</h3>
<p>Nie. Aplikácia funguje celá bez účtu. Účet len zálohuje uložené trasy a synchronizuje ich medzi zariadeniami.</p>
<h3>Ako zmažem účet?</h3>
<p>V aplikácii: Nastavenia → Účet → Zmazať účet. Zmaže sa účet aj trasy na serveri, v iPhone trasy zostanú.</p>
<h3>Funguje aplikácia bez signálu?</h3>
<p>Chodníky, vrcholy, vrstevnice a reliéf sú v aplikácii vždy. Podkladovú mapu a satelit si stiahni vopred v Nastaveniach → Offline mapy.</p>
<h3>Našiel som chybu v mape</h3>
<p>Napíš nám, kde to je a čo je zle, ideálne aj s odkazom na zdroj. Údaje opravujeme len podľa overených zdrojov.</p>
<h3>Ako zmením jazyk aplikácie?</h3>
<p>V Nastaveniach iPhonu → Taternik → Jazyk. Aplikácia je po slovensky, česky a poľsky. Názvy miest sú vždy slovenské a poľské.</p>
<h3>Nechodia mi upozornenia</h3>
<p>Skontroluj, či sú zapnuté v aplikácii (Nastavenia → Upozornenia) aj v Nastaveniach iPhonu → Hlásenia → Taternik. Upozornenia chodia len od 7 do 22 hodín.</p>
""",
    "pl": """
<p class="lead">Napisz na <a href="mailto:{EMAIL}">{EMAIL}</a>, odpowiemy jak najszybciej.</p>

<h2>Częste pytania</h2>
<h3>Czy potrzebuję konta?</h3>
<p>Nie. Cała aplikacja działa bez konta. Konto tylko tworzy kopię zapasową zapisanych tras i synchronizuje je między urządzeniami.</p>
<h3>Jak usunąć konto?</h3>
<p>W aplikacji: Ustawienia → Konto → Usuń konto. Konto i trasy zostaną usunięte z serwera, w iPhonie trasy zostaną.</p>
<h3>Czy aplikacja działa bez zasięgu?</h3>
<p>Ścieżki, szczyty, poziomice i rzeźba terenu są w aplikacji zawsze. Podkład mapy i mapę satelitarną pobierz wcześniej w Ustawieniach → Mapy offline.</p>
<h3>Znalazłem błąd na mapie</h3>
<p>Napisz nam, gdzie to jest i co jest nie tak, najlepiej z odnośnikiem do źródła. Dane poprawiamy tylko na podstawie sprawdzonych źródeł.</p>
<h3>Jak zmienić język aplikacji?</h3>
<p>W Ustawieniach iPhone’a → Taternik → Język. Aplikacja jest po polsku, słowacku i czesku. Nazwy miejsc są zawsze polskie i słowackie.</p>
<h3>Nie przychodzą powiadomienia</h3>
<p>Sprawdź, czy są włączone w aplikacji (Ustawienia → Ostrzeżenia) i w Ustawieniach iPhone’a → Powiadomienia → Taternik. Powiadomienia przychodzą tylko od 7 do 22.</p>
""",
}

CONTENT = {"": ABOUT, "privacy": PRIVACY, "terms": TERMS, "support": SUPPORT}

CSS = """
:root{--bg:#ECEFEC;--card:#FFFFFF;--text:#1C2420;--muted:#5D6964;--line:#E1E6E3;--green:#1F5E4A;--link:#1F5E4A;--warn-bg:#FBEFEC;--warn-line:#C4472F;color-scheme:light dark}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#0F1412;--card:#181F1C;--text:#E6EBE8;--muted:#9FA9A4;--line:#2A3430;--green:#1F5E4A;--link:#86CDB1;--warn-bg:#2B1A16;--warn-line:#E0735C}}
:root[data-theme="dark"]{--bg:#0F1412;--card:#181F1C;--text:#E6EBE8;--muted:#9FA9A4;--line:#2A3430;--green:#1F5E4A;--link:#86CDB1;--warn-bg:#2B1A16;--warn-line:#E0735C}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--bg);color:var(--text);font:17px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif}
.wrap{max-width:720px;margin:0 auto;padding:24px 16px 48px}
header{background:var(--green);border-radius:18px 18px 0 0;color:#fff;overflow:hidden}
.brand{display:flex;align-items:center;gap:12px;padding:22px 24px 0}
.brand img{width:44px;height:44px;border-radius:10px;display:block}
.brand a{color:#fff;text-decoration:none}
.brand .name{font-size:22px;font-weight:700;line-height:1.2}
.brand .tag{font-size:14px;opacity:.85}
.langs{margin-left:auto;font-size:14px;display:flex;gap:10px}
.langs a{color:#fff;opacity:.75;text-decoration:none}
.langs a[aria-current]{opacity:1;font-weight:600;text-decoration:underline;text-underline-offset:3px}
.skyline{display:block;width:100%;height:auto;margin-top:12px}
main{background:var(--card);border-radius:0 0 18px 18px;padding:8px 24px 28px}
h1{font-size:28px;line-height:1.25;margin:20px 0 8px}
h2{font-size:20px;margin:28px 0 6px}
h3{font-size:17px;margin:20px 0 4px}
p,ul{margin:8px 0}
ul{padding-left:22px}
li{margin:4px 0}
a{color:var(--link)}
a[href^="tel:"]{white-space:nowrap}
.lead{font-size:18px}
.meta{color:var(--muted);font-size:14px;margin-top:24px}
.sos{background:var(--warn-bg);border-left:4px solid var(--warn-line);border-radius:8px;padding:12px 14px;margin:16px 0}
nav.pages{display:flex;flex-wrap:wrap;gap:8px 18px;margin:24px 0 0;font-size:15px}
footer{color:var(--muted);font-size:14px;text-align:center;margin-top:20px}
footer a{color:var(--muted)}
@media (max-width:520px){.brand{padding:18px 16px 0}.brand .tag{display:none}main{padding:4px 16px 24px}h1{font-size:24px}}
"""

LANG_REDIRECT = """<script>
try{var l=(navigator.languages&&navigator.languages[0]||navigator.language||"").slice(0,2).toLowerCase();
if((l==="sk"||l==="pl")&&!sessionStorage.getItem("lang"))location.replace("/"+l+"/");}catch(e){}
</script>"""


def url(lang: str, page: str) -> str:
    return f"/{lang}/" + (f"{page}/" if page else "")


def render(lang: str, page: str, root: bool = False) -> str:
    ui = UI[lang]
    body = CONTENT[page][lang]
    for k, v in {"{EMAIL}": EMAIL, "{NAME}": html.escape(NAME), "{L}": lang}.items():
        body = body.replace(k, v)
    title = "Taternik" if not page else f"{ui[page]} – Taternik"
    h1 = ui["tagline"] if not page else ui[page]
    langs = " ".join(
        f'<a href="{url(l, page)}" hreflang="{l}" lang="{l}"'
        + (' aria-current="true"' if l == lang else "")
        + f' onclick="try{{sessionStorage.setItem(\'lang\',\'{l}\')}}catch(e){{}}">{l.upper()}</a>'
        for l in LANGS)
    alternates = "\n".join(f'<link rel="alternate" hreflang="{l}" href="https://taternik.app{url(l, page)}">' for l in LANGS)
    pages = " ".join(f'<a href="{url(lang, p)}">{ui[p]}</a>' for p in PAGES if p != page)
    sos = f'<div class="sos">{EMERGENCY[lang]}</div>' if page in ("", "support") else ""
    meta = f'<p class="meta">{ui["effective"]} {EFFECTIVE[lang]}.</p>' if page in ("privacy", "terms") else ""
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(ui['tagline'])}">
<link rel="icon" href="/icon.png">
<link rel="apple-touch-icon" href="/icon.png">
{alternates}
<style>{CSS}</style>
{LANG_REDIRECT if root else ""}
</head>
<body>
<div class="wrap">
<header>
  <div class="brand">
    <a href="{url(lang, '')}"><img src="/icon.png" alt=""></a>
    <div><a href="{url(lang, '')}"><div class="name">Taternik</div></a><div class="tag">{ui['tagline']}</div></div>
    <nav class="langs" aria-label="Language">{langs}</nav>
  </div>
  <img class="skyline" src="/skyline.png" alt="">
</header>
<main>
<h1>{h1}</h1>
{sos}
{body}
{meta}
<nav class="pages">{pages}</nav>
</main>
<footer>© 2026 Taternik · <a href="mailto:{EMAIL}">{EMAIL}</a></footer>
</div>
</body>
</html>
"""


NOT_FOUND = """<!doctype html>
<html lang="cs"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Taternik</title><style>body{margin:0;font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;
background:#ECEFEC;color:#1C2420;display:grid;place-items:center;min-height:100vh;text-align:center;padding:16px}
a{color:#1F5E4A}@media (prefers-color-scheme:dark){body{background:#0F1412;color:#E6EBE8}a{color:#86CDB1}}</style></head>
<body><div><p>Stránka nenalezena · Stránka sa nenašla · Nie znaleziono strony</p>
<p><a href="/cs/">Česky</a> · <a href="/sk/">Slovensky</a> · <a href="/pl/">Polski</a></p></div></body></html>
"""


def main() -> None:
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    shutil.copy(os.path.join(MAIL_IMAGES, "icon.png"), os.path.join(OUT, "icon.png"))
    shutil.copy(os.path.join(MAIL_IMAGES, "skyline.png"), os.path.join(OUT, "skyline.png"))
    for lang in LANGS:
        for page in PAGES:
            d = os.path.join(OUT, lang, page)
            os.makedirs(d, exist_ok=True)
            with open(os.path.join(d, "index.html"), "w", encoding="utf-8") as f:
                f.write(render(lang, page))
    with open(os.path.join(OUT, "index.html"), "w", encoding="utf-8") as f:
        f.write(render("cs", "", root=True))
    with open(os.path.join(OUT, "404.html"), "w", encoding="utf-8") as f:
        f.write(NOT_FOUND)
    print(f"built {len(LANGS) * len(PAGES) + 2} pages into {OUT}")


if __name__ == "__main__":
    main()
