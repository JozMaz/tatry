import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, List, P } from "@/components/ui/typography";
import { CONTROLLER_NAME } from "@/lib/site";

export default function PrivacyPl() {
  return (
    <>
      <Lead>
        Taternik działa także bez konta. Nie używa reklam, analityki ani śledzenia. Lokalizacja zostaje w iPhonie. Na
        nasz serwer trafia tylko to, czego wymaga konto i powiadomienia, które sam włączysz.
      </Lead>

      <H2>Kto odpowiada za przetwarzanie</H2>
      <P>
        Administratorem danych osobowych jest {CONTROLLER_NAME}, autor aplikacji Taternik. Kontakt: <Mail />.
      </P>

      <H2>Co przetwarzamy i dlaczego</H2>
      <H3>Bez konta</H3>
      <P>
        Aplikacja nic do nas nie wysyła. Trasy, ustawienia i pobrane mapy są tylko w iPhonie. Lokalizacja służy
        wyłącznie do pokazania pozycji na mapie i nigdzie nie jest wysyłana.
      </P>

      <H3>Konto (opcjonalne)</H3>
      <P>Konto służy do kopii zapasowej i synchronizacji zapisanych tras między urządzeniami. Przechowujemy:</P>
      <List>
        <li>adres e-mail (przy logowaniu przez Apple ten, który przekaże Apple, często ukryty adres),</li>
        <li>hasło wyłącznie jako bezpieczny skrót (scrypt), jeśli rejestrujesz się e-mailem,</li>
        <li>
          identyfikator konta Apple lub Google, w przypadku Apple także token potrzebny do cofnięcia logowania przy
          usunięciu konta,
        </li>
        <li>zapisane trasy: nazwę, punkty trasy i jej ustawienia,</li>
        <li>logowania na urządzeniach: tylko skrót tokenu logowania, czas utworzenia i ostatniego użycia.</li>
      </List>
      <P>
        Nie przechowujemy imion, zdjęć ani lokalizacji poza zapisanymi trasami. Podstawa prawna: wykonanie umowy, czyli
        udostępnienie konta, o które prosisz (art. 6 ust. 1 lit. b RODO).
      </P>

      <H3>E-maile</H3>
      <P>
        Przy rejestracji e-mailem i przy zmianie hasła wysyłamy wiadomość z 6-cyfrowym kodem. Kod przechowujemy tylko
        jako skrót i jest ważny 15 minut. Innych wiadomości (newsletterów, reklam) nie wysyłamy.
      </P>

      <H3>Powiadomienia (opcjonalne, bez konta)</H3>
      <P>
        Gdy włączysz powiadomienia o lawinach lub zamknięciach szlaków, zapiszemy adres iPhone’a do powiadomień od Apple
        (push token), język i wybrane tematy. Nie są powiązane z kontem. Gdy wyłączysz wszystkie powiadomienia, adres
        zostanie usunięty. Podstawa prawna: świadczenie usługi, o którą prosisz (art. 6 ust. 1 lit. b RODO).
      </P>

      <H3>Działanie serwera i ochrona przed nadużyciami</H3>
      <P>
        Serwer widzi adres IP każdego żądania i używa go do ograniczania liczby prób logowania. Logi techniczne (czas,
        adres żądania, błędy) Cloudflare przechowuje najwyżej 7 dni. Podstawa prawna: prawnie uzasadniony interes w
        bezpiecznym działaniu usługi (art. 6 ust. 1 lit. f RODO).
      </P>

      <H2>Usługi, z którymi aplikacja łączy się bezpośrednio</H2>
      <P>
        Podkłady mapowe, komunikaty lawinowe i zdjęcia aplikacja pobiera bezpośrednio od ich dostawców. Widzą oni przy
        tym adres IP iPhone’a, tak jak przy każdej stronie internetowej. Nic więcej aplikacja im nie wysyła.
      </P>
      <List>
        <li>OpenFreeMap (podkład mapy) i Amazon Web Services (Terrain Tiles, ogólna rzeźba terenu),</li>
        <li>
          ZBGIS – Úrad geodézie, kartografie a katastra SR i Geoportal GUGiK (mapa satelitarna, ortofotomapa),
        </li>
        <li>TOPR (pliki na avalanche.report) i Stredisko lavínovej prevencie HZS – komunikaty lawinowe,</li>
        <li>Wikimedia Commons (zdjęcia miejsc),</li>
        <li>Apple i Google, jeśli logujesz się przez nie.</li>
      </List>

      <H2>Kto przetwarza dane w naszym imieniu</H2>
      <List>
        <li>Cloudflare, Inc. – serwer i baza danych. Baza danych jest przechowywana w UE.</li>
        <li>Resend, Inc. (USA) – wysyłanie wiadomości z kodami.</li>
        <li>Apple (Apple Push Notification service) – dostarczanie powiadomień.</li>
      </List>
      <P>
        Jeśli dane są przekazywane poza UE, odbywa się to na podstawie standardowych klauzul umownych Komisji Europejskiej
        lub ram EU–US Data Privacy Framework.
      </P>

      <H2>Jak długo przechowujemy dane</H2>
      <List>
        <li>
          Konto i trasy: do usunięcia konta. Usunięta trasa pozostaje do usunięcia konta tylko jako wpis bez treści, aby
          usunięcie dotarło też do Twoich innych urządzeń.
        </li>
        <li>Kody z e-maili: 15 minut.</li>
        <li>
          Adres do powiadomień: dopóki nie wyłączysz powiadomień albo Apple nie uzna go za nieważny (np. po usunięciu
          aplikacji).
        </li>
        <li>Logi techniczne: najwyżej 7 dni. Kopia zapasowa bazy danych: najwyżej 30 dni.</li>
      </List>

      <H2>Usunięcie konta</H2>
      <P>
        W aplikacji: Ustawienia → Konto → Usuń konto. Konto, trasy i logowania zostaną od razu usunięte z serwera, a w
        Apple zostanie też cofnięte logowanie do aplikacji. Trasy w iPhonie zostaną. Z kopii zapasowej bazy danych
        znikną najpóźniej po 30 dniach. Konto usuniemy też na prośbę wysłaną e-mailem.
      </P>

      <H2>Twoje prawa</H2>
      <P>
        Masz prawo dostępu do swoich danych, ich sprostowania, usunięcia, ograniczenia przetwarzania i przenoszenia oraz
        prawo sprzeciwu. Wystarczy napisać na <Mail />. Możesz też złożyć skargę do organu nadzorczego: w Polsce do
        Prezesa Urzędu Ochrony Danych Osobowych (uodo.gov.pl), na Słowacji do Úradu na ochranu osobných údajov SR
        (dataprotection.gov.sk), w Czechach do Úřadu pro ochranu osobních údajů (uoou.gov.cz).
      </P>

      <H2>Zmiany</H2>
      <P>Aktualna wersja jest zawsze na tej stronie.</P>
    </>
  );
}
