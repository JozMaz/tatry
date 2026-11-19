import { Mail } from "@/components/ui/Mail";
import { H2, H3, Lead, P } from "@/components/ui/typography";

export default function SupportSk() {
  return (
    <>
      <Lead>
        Napíš na <Mail />, ozveme sa čo najskôr.
      </Lead>

      <H2>Časté otázky</H2>
      <H3>Potrebujem účet?</H3>
      <P>Nie. Aplikácia funguje celá bez účtu. Účet len zálohuje uložené trasy a synchronizuje ich medzi zariadeniami.</P>

      <H3>Ako zmažem účet?</H3>
      <P>V aplikácii: Nastavenia → Účet → Zmazať účet. Zmaže sa účet aj trasy na serveri, v iPhone trasy zostanú.</P>

      <H3>Funguje aplikácia bez signálu?</H3>
      <P>
        Chodníky, vrcholy, vrstevnice a reliéf sú v aplikácii vždy. Podkladovú mapu a satelit si stiahni vopred v
        Nastaveniach → Offline mapy.
      </P>

      <H3>Našiel som chybu v mape</H3>
      <P>Napíš nám, kde to je a čo je zle, ideálne aj s odkazom na zdroj. Údaje opravujeme len podľa overených zdrojov.</P>

      <H3>Ako zmením jazyk aplikácie?</H3>
      <P>
        V Nastaveniach iPhonu → Taternik → Jazyk. Aplikácia je po slovensky, česky a poľsky. Názvy miest sú vždy
        slovenské a poľské.
      </P>

      <H3>Nechodia mi upozornenia</H3>
      <P>
        Skontroluj, či sú zapnuté v aplikácii (Nastavenia → Upozornenia) aj v Nastaveniach iPhonu → Hlásenia → Taternik.
        Upozornenia chodia len od 7 do 22 hodín.
      </P>
    </>
  );
}
