import { Lead, List, P } from "@/components/ui/typography";

export default function AboutSk() {
  return (
    <>
      <Lead>Podrobná mapa celých Tatier, slovenskej aj poľskej strany. Pomôcka na plánovanie túr a orientáciu, nie hra.</Lead>
      <List>
        <li>Vlastná mapa s reliéfom a vrstevnicami z LIDARu, značené aj neznačené chodníky, vrcholy, sedlá, plesá a chaty.</li>
        <li>Plánovač trás s dĺžkou, prevýšením a časom chôdze.</li>
        <li>Offline mapy pre miesta bez signálu.</li>
        <li>Lavínové predpovede Strediska lavínovej prevencie HZS a TOPR a zimné uzávery chodníkov.</li>
        <li>Telefóny na záchranárov a horské chaty, overené na oficiálnych stránkach.</li>
      </List>
      <P>
        Aplikácia je pre iPhone, po slovensky, česky a poľsky. Účet nie je potrebný. <strong>Čoskoro v App Store.</strong>
      </P>
    </>
  );
}
