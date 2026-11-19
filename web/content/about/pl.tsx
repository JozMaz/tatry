import { Lead, List, P } from "@/components/ui/typography";

export default function AboutPl() {
  return (
    <>
      <Lead>
        Szczegółowa mapa całych Tatr, po polskiej i słowackiej stronie. Pomoc w planowaniu wycieczek i orientacji, a nie
        gra.
      </Lead>
      <List>
        <li>
          Własna mapa z rzeźbą terenu i poziomicami z LIDAR-u, szlaki znakowane i ścieżki nieznakowane, szczyty,
          przełęcze, stawy i schroniska.
        </li>
        <li>Planer tras z długością, przewyższeniem i czasem przejścia.</li>
        <li>Mapy offline na miejsca bez zasięgu.</li>
        <li>Komunikaty lawinowe TOPR i Strediska lavínovej prevencie HZS oraz zimowe zamknięcia szlaków.</li>
        <li>Telefony do ratowników i schronisk, sprawdzone na oficjalnych stronach.</li>
      </List>
      <P>
        Aplikacja jest na iPhone’a, po polsku, słowacku i czesku. Konto nie jest potrzebne.{" "}
        <strong>Wkrótce w App Store.</strong>
      </P>
    </>
  );
}
