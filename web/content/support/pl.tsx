import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, P } from "@/components/ui/typography";

export default function SupportPl() {
  return (
    <>
      <Lead>
        Napisz na <Mail />, odpowiemy jak najszybciej.
      </Lead>

      <H2>Częste pytania</H2>
      <H3>Czy potrzebuję konta?</H3>
      <P>
        Nie. Cała aplikacja działa bez konta. Konto tylko tworzy kopię zapasową zapisanych tras i synchronizuje je między
        urządzeniami.
      </P>

      <H3>Jak usunąć konto?</H3>
      <P>W aplikacji: Ustawienia → Konto → Usuń konto. Konto i trasy zostaną usunięte z serwera, w iPhonie trasy zostaną.</P>

      <H3>Czy aplikacja działa bez zasięgu?</H3>
      <P>
        Ścieżki, szczyty, poziomice i rzeźba terenu są w aplikacji zawsze. Podkład mapy i mapę satelitarną pobierz
        wcześniej w Ustawieniach → Mapy offline.
      </P>

      <H3>Znalazłem błąd na mapie</H3>
      <P>
        Napisz nam, gdzie to jest i co jest nie tak, najlepiej z odnośnikiem do źródła. Dane poprawiamy tylko na
        podstawie sprawdzonych źródeł.
      </P>

      <H3>Jak zmienić język aplikacji?</H3>
      <P>
        W Ustawieniach iPhone’a → Taternik → Język. Aplikacja jest po polsku, słowacku i czesku. Nazwy miejsc są zawsze
        polskie i słowackie.
      </P>

      <H3>Nie przychodzą powiadomienia</H3>
      <P>
        Sprawdź, czy są włączone w aplikacji (Ustawienia → Ostrzeżenia) i w Ustawieniach iPhone’a → Powiadomienia →
        Taternik. Powiadomienia przychodzą tylko od 7 do 22.
      </P>
    </>
  );
}
