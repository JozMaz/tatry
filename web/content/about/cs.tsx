import { Lead, List, P } from "@/components/ui/typography";

export default function AboutCs() {
  return (
    <>
      <Lead>Podrobná mapa celých Tater, slovenské i polské strany. Pomůcka pro plánování túr a orientaci, ne hra.</Lead>
      <List>
        <li>Vlastní mapa s reliéfem a vrstevnicemi z LIDARu, značené i neznačené chodníky, vrcholy, sedla, plesa a chaty.</li>
        <li>Plánovač tras s délkou, převýšením a časem chůze.</li>
        <li>Offline mapy pro místa bez signálu.</li>
        <li>Lavinové předpovědi Strediska lavínovej prevencie HZS a TOPR a zimní uzávěry chodníků.</li>
        <li>Telefony na záchranáře a horské chaty, ověřené na oficiálních stránkách.</li>
      </List>
      <P>
        Appka je pro iPhone, česky, slovensky a polsky. Účet není potřeba. <strong>Brzy v App Store.</strong>
      </P>
    </>
  );
}
