import { Mail } from "@/components/ui/Mail";
import { H2, Lead, List, P } from "@/components/ui/typography";

export default function TermsPl() {
  return (
    <>
      <Lead>
        Taternik to pomoc w planowaniu i orientacji w Tatrach. Nie zastępuje własnego osądu, doświadczenia, oficjalnych
        informacji ani uwagi w terenie.
      </Lead>

      <H2>Aplikacja</H2>
      <P>Aplikacja jest bezpłatna i korzystasz z niej na własną odpowiedzialność.</P>

      <H2>Dane w aplikacji</H2>
      <List>
        <li>
          Szlaki, nazwy, zamknięcia i inne dane pochodzą z OpenStreetMap i ze źródeł oficjalnych (Tatrzański Park
          Narodowy, Správa TANAP, GUGiK, ZBGIS). Sprawdzamy je, ale mogą być niepełne, niedokładne lub nieaktualne. Teren
          i oznakowanie się zmieniają.
        </li>
        <li>Czas przejścia to szacunek według normy DIN 33466, bez przerw.</li>
        <li>Trudność T1–T6 jest orientacyjna. Ścieżka bez oznaczenia nie musi być łatwa.</li>
        <li>
          Warstwa lawinowa to tylko orientacyjna wskazówka wyprowadzona z prognozy. Decyduje oficjalny komunikat lawinowy
          TOPR i HZS oraz ocena terenu na miejscu.
        </li>
        <li>
          Gdy dane w aplikacji różnią się od oznakowania w terenie albo od informacji parku narodowego lub ratowników,
          obowiązuje oznakowanie i ich informacje.
        </li>
      </List>

      <H2>Zasady w parkach narodowych</H2>
      <P>
        W TPN i TANAP wolno chodzić tylko szlakami znakowanymi. Ścieżki nieznakowane i taternickie aplikacja pokazuje dla
        kompletności. Wejście na nie jest dozwolone tylko z przewodnikiem lub dla taterników zgodnie z zasadami parku.
        Szlaki wysokogórskie po słowackiej stronie są zimą zamknięte. Przestrzegaj regulaminu parku.
      </P>

      <H2>W nagłym wypadku</H2>
      <P>
        Dzwoń pod 112, w Polsku do TOPR 985 lub +48 601 100 300, na Słowacji do Horskej záchrannej služby 18 300. W górach
        może nie być zasięgu, a bateria się rozładuje, dlatego miej ze sobą także papierową mapę.
      </P>

      <H2>Konto</H2>
      <P>
        Konto jest opcjonalne i możesz je w każdej chwili usunąć w aplikacji. Jeśli ktoś je nadużywa, na przykład do
        masowych automatycznych zapytań, możemy je zablokować.
      </P>

      <H2>Odpowiedzialność</H2>
      <P>
        W zakresie dozwolonym przez prawo nie odpowiadamy za szkody wynikłe z korzystania z aplikacji lub z
        niedokładności danych. Nie ogranicza to praw, które przysługują Ci z mocy prawa, na przykład jako konsumentowi.
      </P>

      <H2>Źródła danych</H2>
      <P>
        Źródła i licencje danych są w aplikacji w Ustawieniach → Źródła i licencje. Kontakt: <Mail />.
      </P>
    </>
  );
}
