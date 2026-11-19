# Taternik

Appka se jmenuje **Taternik** (od 13. 11. 2026). Interní označení projektu zůstávají `tatry` (bundle id `app.tatry.Tatry`, složka `ios/Tatry`, repozitář) – jejich změna by rozbila podepisování a přihlášení přes Apple a Google.

iOS appka (SwiftUI + MapLibre) pro Vysoké a Belianske Tatry (SK i PL). Ukazuje všechny cestičky a vrcholy, které se podařilo dohledat, a vede si deník prošlých vrcholů, cestiček a výletů.

## Struktura

```
data-pipeline/   Python: stažení a zpracování dat → ios/Tatry/Resources/*.geojson
ios/             Xcode projekt (generuje se z project.yml přes XcodeGen)
backend/         server: účty a záloha tras (Cloudflare Workers + D1, e-maily přes Resend) – viz backend/README.md
web/             web taternik.app v Next.js: o appce, ochrana osobních údajů, podmínky, podpora (cs/sk/pl) – viz web/README.md
```

## Data

| Zdroj | Co dodává |
|---|---|
| OpenStreetMap (Overpass) | cestičky včetně neznačených a horolezeckých přístupů, značené trasy, vrcholy, sedla, plesa, chaty, rozcestníky |
| ZBGIS – geografické názvy (SK, CC BY 4.0) | doplnění a ověření vrcholů, sedel a ples na slovenské straně |
| PRNG (PL, GUGiK) | totéž na polské straně (szczyty, przełęcze, stawy) |
| Wikidata (CC0) | jména v sk/pl/cs/hu/de, výška, fotka; drobné štíty, veže a sedla, které v OSM chybí |
| AWS Terrain Tiles | převýšení a výškové profily úseků, vlastní vrstevnice (25 m), stínování a sklon svahů |
| LIDAR: ÚGKK SR DMR 5.0 (SK, WCS 4 m) a GUGiK NMT (PL, WCS 5 m) | ostrý stínovaný reliéf (dlaždice z11–z15) a vrstevnice. Slovenská služba vrací elipsoidické výšky, proto se od nich odečítá kvazigeoid (rovina nafitovaná na překryvu SK/PL, ~42 m), viz `GEOID_SK` v `lidar.py` |
| ZBGIS – vrstva Chodník (SK, GKÚ, CC BY 4.0) | pěšiny, které v OSM chybí (jen v parku, ≥ 40 m od OSM) |
| BDOT10k – ścieżki (PL, GUGiK, open data) | totéž na polské straně |
| Správa TANAP (ArcGIS) | oficiální značené chodníky: **ověření barev**, zimní uzávěry, zákaz psů |
| Tatrzański Park Narodowy (gis.tpn.pl) | oficiální szlaki (ověření barev), řetězy/kramle/žebříky, **aktuální uzávěry** |
| OpenFreeMap (OpenMapTiles) | jen terén podkladu: les, kleč, louky, skály, suť, voda, silnice, obce (bez cizích cest a vrcholů) |

Pipeline rozseká cesty na úseky mezi křižovatkami (to je jednotka, kterou v appce ťukáš). Body z různých zdrojů spojí podle vzdálenosti a podobnosti jmen a výsledek zkontroluje v `data-pipeline/report.md`.

### Aktualizace dat

```sh
cd data-pipeline
python3 -m venv .venv && .venv/bin/pip install requests "shapely<2.1" Pillow contourpy "rasterio<1.5"
.venv/bin/python -I fetch_osm.py      # --refresh pro nové stažení
.venv/bin/python -I fetch_dem.py
.venv/bin/python -I fetch_names.py
.venv/bin/python -I fetch_photos.py   # fotky z Wikimedia Commons (Wikidata P18 / úvodní obrázek Wikipedie), jen s autorem a licencí
.venv/bin/python -I fetch_official.py # ZBGIS chodníky, TANAP a TPN trasy/zajištění/uzávěry (--refresh)
.venv/bin/python -I bdot_paths.py     # BDOT10k ścieżki (potřebuje cache/bdot/x z 1217_SHP.zip)
cp ../ios/Tatry/Resources/segments.geojson cache/segments.prev.geojson
.venv/bin/python -I build.py          # → ios/Tatry/Resources + report.md
.venv/bin/python -I idmap.py cache/segments.prev.geojson  # převod starých ID úseků (zapsané výlety přežijí)
.venv/bin/python -I lidar.py          # LIDAR → reliéf ios/Tatry/Resources/relief/{z}/{x}/{y}.webp
.venv/bin/python -I check_dem.py      # kontrola výškového modelu (falešné díry/špičky), musí projít
.venv/bin/python -I dem_grid.py       # LIDAR mřížka (~12 m) pro výškové profily a převýšení cest
.venv/bin/python -I glyphs.py         # písma pro mapu (SDF glyphy) do appky: Alegreya (štíty, OFL, data-pipeline/fonts) + Noto Sans
.venv/bin/python -I clip_tiles.py     # jen Tatry: smaže dlaždice reliéfu/terénu mimo obrys (TANAP + TPN + 500 m, outline.geojson z build.py)
.venv/bin/python -I terrain_detail.py # z LIDARu → vektorové dlaždice terrain/: stínové fleky, vrstevnice po 10 m,
                                      # skvrnky ve skalách (plochy skal/sutí z OSM cache/osm_rock.json), skalní hrany (potřebuje tippecanoe)
.venv/bin/python -I slope.py          # stínování a třídy sklonu → slope_*.png
.venv/bin/python -I render_preview.py # kontrolní PNG do cache/
```

ID úseků jsou odvozená z ID uzlů v OSM. Když se úsek při aktualizaci rozdělí nebo změní, `id_map.json` ho převede na nové úseky a appka zapsané výlety sama přemapuje.

**Opravy dat jen s doložením.** Barvy značení se doplňují jen tehdy, když úsek leží na oficiální trase TANAP nebo TPN (a navazuje na úsek stejné barvy), případně ručně ve `fixes.json`, kde každá položka musí uvádět zdroj. Neověřená podezřelá místa vypíše `report.md` (sekce „Unverified gap candidates“) a nic se s nimi automaticky nedělá. Overpass zrcadla starší než 48 h se odmítají, protože některá jsou měsíce pozadu.

## iOS

```sh
brew install xcodegen
cd ios && xcodegen generate
# na iPhone (tým N55SYW5XMC, automatické podepisování)
xcodebuild -project Tatry.xcodeproj -scheme Tatry -destination 'id=<UDID>' \
  -derivedDataPath build/dd -clonedSourcePackagesDirPath build/spm -allowProvisioningUpdates build
xcrun devicectl device install app --device <UDID> build/dd/Build/Products/Debug-iphoneos/Tatry.app
```

Testy: stejný příkaz s `test` místo `build`.

Debug argumenty při spuštění (jen v Debug buildu): `-demoSeed` (ukázkové výlety), `-demoSelect "Rysy"`, `-demoDraft`, `-demoTab stats|places|hikes`, `-demoBase tatry|satellite`, `-demoFocus lat,lon,zoom`.

Mapa ukazuje jen Tatry: okolí za obrysem TANAP + TPN (+500 m, `outline.geojson`) zůstává vidět pod lehkým závojem, data mimo obrys build.py vyřadí a střed mapy se drží v obdélníku kolem Tater: během tahu prstem se střed vrací hned po každém kroku gesta (mapa klouže po okraji) a doběhy po puštění prstů / dvojklik se kontrolují předem v `shouldChangeFrom` – cíl venku se nahradí vlastním plynulým doběhem k okraji. Hranice se nikdy nepřenastavují za běhu (`maximumScreenBounds` v MapLibre při každém nastavení skočí kamerou a utne animaci). Moje poloha mimo Tatry mapu neposune – na okraji obrazovky ukáže šipku se vzdáleností. Podkladová mapa je vlastní (`ios/Tatry/Resources/TatryStyle.json`), vizuální identita „tatranská žula za soumraku“: chladné břidlicové stíny, ostré fleky skal a žulová zrnitost, tyrkysová plesa, šalvějová zeleň, terakotové vrstevnice a vrcholy jako drobné bílé body. Skály mají jemnou texturu (opakující se vzorek drobných šikmých skvrnek, `MapIcons.grain`), vrstevnice jsou vyhlazené a jejich čísla vždy stojí horní stranou do kopce (linie jsou orientované kopcem vlevo, `keepsTextUpright = false`). Štíty jsou písmem Alegreya Bold Italic, všechna písma jsou přibalená v appce (`Resources/glyphs`), takže popisky fungují offline. Má plastický reliéf, ztmavené strmé svahy, vrstevnice a krajinný pokryv z OpenFreeMap. Volitelně jde zapnout vrstvu „Sklon svahů“ (třídy 25/30/35/40/45°) a satelitní snímky (národní ortofoto: slovenská strana z ZBGIS – Ortofotomozaika SR, © GKÚ Bratislava, NLC, CC BY 4.0; polská strana z WMS GUGiK, volně použitelné. Polská vrstva je dospod, protože mimo Polsko vrací černou/bílou, slovenská je nahoře a mimo Slovensko je průhledná. Esri World Imagery bylo nad Tatrami slepené z různě nasvícených snímků s velmi tmavými bloky. Polská ortofotomapa je složená z listů 1:5000 z různých náletů (namodralý, olivový…), proto ji appka při načítání barevně vyrovnává: `data-pipeline/sat_fetch.py` stáhne obě ortofotomapy (z14), `sat_balance.py` spočítá pro každý list lineární korekci barev, aby navazoval na sousedy a na slovenské snímky v pásu, kde se překrývají, a zbytek na švu rozprostře do plynulého přechodu (~1 km). Výsledek je `ios/Tatry/Resources/sat_pl_balance.json` a `SatelliteImagery.swift` ho přes `MLNNetworkConfigurationDelegate.didReceiveResponse` použije na každou dlaždici GUGiK. Slovenským okrajovým dlaždicím ořízne světlý 1px lem na hranici. Rozdílné stíny z různé denní doby náletů korekce barev odstranit nemůže).

## Offline mapy

Vždy offline (přímo v appce) jsou cestičky, body, vrstevnice, LIDAR reliéf, sklon svahů a písma. Ze serverů jde zbytek mapy, který se dá stáhnout v Nastavení → Offline mapy (`ios/Tatry/Data/OfflineMaps.swift`):

- **Mapa Tater:** vektorové dlaždice OpenFreeMap z8–14 (les, louky, voda, obce, silnice) a globální reliéf Terrain Tiles z9–11 (vrstva `base-hillshade` je od zoomu 11 neviditelná, proto má maxzoom 11). Celkem asi 1 400 dlaždic a 51 MB.
- **Satelit:** ZBGIS a GUGiK z9 až z16 (základní, asi 13 000 pozic) nebo z17 (podrobný, asi 53 000 pozic). Od z14 se stahuje jen do 3 km od obrysu Tater. Prázdné dlaždice se uloží jako prázdný soubor a jejich podrobnější dlaždice se přeskočí. Prázdná je u SK průhledná, u PL černá nebo bílá „no-data“. Dlaždice mimo `bounds` zdroje ve stylu se nestahují, mapa o ně nežádá a ZBGIS na ně vrací 503.

Jak to funguje:

- Rozsah pro každý zoom pokrývá polovinu vysokého displeje kolem obdélníku, ve kterém se drží střed mapy, s rezervou 30 %.
- Dlaždice se ukládají do `Application Support/OfflineMaps/<zdroj>/<z>/<x>/<y>`. iOS je nemaže a nejsou v záloze.
- `OfflineTileProtocol` (URLProtocol) je zapojený do URL session MapLibre přes `MLNNetworkConfiguration.sessionConfiguration`, nastavuje se v `TatryApp.init` před vytvořením mapy. Požadavek na staženou dlaždici obslouží ze souboru, prázdný soubor vrátí jako 404. Ostatní požadavky jdou na síť.
- OpenFreeMap má v URL verzi dat, proto se dlaždice párují jen podle z/x/y a TileJSON se ukládá zvlášť.
- Satelitní dlaždice ze souborů procházejí stejnou úpravou barev jako online (`SatelliteImagery`).
- Stahuje se, jen když je appka otevřená, a displej mezitím nezhasne. Přerušené stahování naváže, protože existující soubory se přeskočí. Na mobilních datech se appka zeptá. Bez internetu ukáže mapa hlášku, pokud zobrazená část není stažená.
- Kontrola proti skutečným serverům na Macu: mapa 1 409 dlaždic a 51 MB za 43 s, satelit do z13 1 188 dlaždic bez chyb.

## Účty a záloha tras

Účet je nepovinný. Bez přihlášení se trasy ukládají jen v iPhonu jako dřív, s přihlášením se zálohují a synchronizují mezi zařízeními. Server je v `backend/` (endpointy, nasazení, lokální běh: `backend/README.md`).

- Přihlášení přes Apple (`SignInWithAppleButton`, nonce), Google (OAuth 2.0 + PKCE v `ASWebAuthenticationSession`, bez Google SDK) nebo e-mailem a heslem. Registrace e-mailem se ověřuje 6místným kódem z e-mailu, pole má `.oneTimeCode`, takže ho iOS nabídne z Mailu. Heslo: aspoň 8 znaků, velké písmeno, číslice, kontroluje appka i server. Zapomenuté heslo jde obnovit stejným kódem.
- Token přihlášení je v Keychainu (`AccountStore`, `Data/Account.swift`), adresa serveru a Google client ID v `ios/Config/Tatry.xcconfig`, lokální přepsání v `ios/Config/Local.xcconfig` (necommituje se).
- Synchronizace: `PlannedRoute.needsUpload` označí změněné trasy, smazané se pamatují do odeslání. Posílá se chvíli po uložení či smazání, při návratu do appky, po obnovení signálu a stažením seznamu tras dolů. Vyhrává novější změna, neodeslaná novější změna v telefonu se nepřepíše.
- Odhlášení se zeptá, jestli trasy nechat v iPhonu. Smazání účtu smaže účet i trasy na serveru, v iPhonu zůstanou.
- Nastavení → Účet: přihlášení, stav zálohy, odhlášení, smazání účtu (Apple to vyžaduje).

## Obtížnost cest a lavinová vrstva

- **Obtížnost:** štítky T1–T6 (stupnice SAC, `sac` v datech) přímo na cestě. **Ve výchozím stavu jsou vypnuté**, zapínají se v menu vrstev („Obtížnost T1–T6“). Každý úsek má nejvýš jeden štítek uprostřed a jen když je dost dlouhý (T1–T2 od 400 m, ostatní od 150 m; všechny od přiblížení 12,5). Delší úseky mají přednost. Díky tomu cesta složená z mnoha krátkých úseků není přeplněná. T1–T2 jsou světlé (bílý podklad), T3 šedý, T4 černý, T5 červený, T6 tmavě červený (`MapIcons.difficultyBadge`). T5–T6 jsou ve vrstvě nad popisky míst (`seg-sac-high`), aby je na hustém hřebeni, třeba na Orlí Perći, nepřebily názvy vrcholů. Cesta bez štítku má obtížnost neznámou, což říká i legenda. Značka „‼“ zůstala jen u horolezeckých výstupů. Plánovač se nemění.
- **Lavinová vrstva** (menu vrstev → Terén → „Lavinové svahy“, nebo „Ukázat ohrožené svahy na mapě“ v lavinové předpovědi): svahy strmější než 30°, kde podle platné předpovědi daného regionu platí lavinový problém, tedy jeho výška i orientace. Barva podle stupně (EAWS) ve výšce buňky, sytost podle strmosti (30–35°, 35–40°, 40°+). Data `aval_terrain.bin` (`data-pipeline/avalanche_terrain.py`): buňky ~38 m z LIDAR mřížky. U každé je sklon a orientace nejstrmější z 2×2 buněk, výška a lavinový region EAWS (SK-01 až SK-03 HZS, PL-12 TOPR; hranice `fetch_eaws_regions.py` z gitlab.com/eaws/eaws-regions, CC0). Jen uvnitř obrysu Tater. Appka z toho a z předpovědí poskládá obrázek (`AvalancheTerrain`), přepočítá ho při každé nové předpovědi. „Hranice lesa“ v předpovědi = 1550 m. Na mapě je legenda s upozorněním, že jde jen o orientační vodítko.

## Notifikace

V Nastavení → Upozornění jsou tři přepínače, výchozí stav je vypnuto: změna lavinového stupně, nová lavinová předpověď a zimní uzávěry chodníků. O povolení iOS se appka zeptá až u prvního zapnutí. Účet k notifikacím není potřeba. Appka pošle serveru push adresu a volby (`Data/Notifications.swift`). Ťuknutí na lavinovou notifikaci otevře předpověď. Server: `backend/README.md` → Notifikace.

## Další kroky

- Import GPX (Strava, hodinky) s automatickým vybarvením prošlých úseků.
- Fotky k výletům.
- U sedel na slovenské straně, která jsou jen v polské Wikipedii, chybí slovenská jména.

## Plánovač tras a Pomoc

- Trasa se tvoří body: podržením prstu na cestičce nebo ťuknutím na místo (vrchol, sedlo, chata…). Body jsou očíslované, pořadí se mění přetažením v „Body a profil“. Ukládají se jen body; cesta se počítá znovu z aktuálních dat (`ios/Tatry/Data/Router.swift`).
- Nejlepší cesta: Dijkstra podle času chůze. Neznačené cesty jsou silně penalizované, volně se použijí jen v okolí bodu, který na nich leží (vše neznačené dosažitelné z bodu bez překročení značené trasy). Volba „Používat i neznačené cesty“ penalizaci zmírní pro celou trasu.
- Čas chůze podle DIN 33466 (4 km/h, 300 m/h nahoru, 500 m/h dolů) po úsecích mezi body, bez přestávek. Bývá konzervativnější než časy na směrovkách.
- Záložka Pomoc: HZS 18 300, TOPR 985 / +48 601 100 300, 112, aplikace záchranářů a telefony chat. Vše ověřené na oficiálních webech, se zdrojem a datem v `data-pipeline/contacts.json` (build.py ho kopíruje do appky).
- Lavinové nebezpečí (`ios/Tatry/Data/Avalanche.swift`, `Views/AvalancheViews.swift`) se bere živě z oficiálních předpovědí ve formátu EAWS CAAML v6 JSON, vždy soubor na dnešek a na zítřek:
  - Polsko: TOPR, `static.avalanche.report/eaws_bulletins/{den}/{den}-PL-12.json`, text polsky, časy bez zóny (polský místní čas);
  - Slovensko: Stredisko lavínovej prevencie HZS, `static.laviny.sk/bulletins/{den}/{den}_SK_sk_CAAMLv6_2022.json`, text slovensky. Ze souboru se berou jen regiony SK-01 až SK-03 (Vysoké Tatry východ a západ, Západné Tatry).

  Jako platná se ukazuje nejnovější vydaná předpověď, jejíž platnost zahrnuje teď. Prošlá se jako platná nikdy neukáže. Večer vydaná předpověď na další den je vidět jako „Další předpověď“. Stahuje se při spuštění, každých 15 min, při návratu do appky a stažením seznamu dolů. Poslední soubory se ukládají pro chvíle bez signálu.

  Na mapě je vlevo nahoře štítek s nejvyšším platným stupněm, mimo sezónu se neukazuje. V Pomoci je souhrn a celá předpověď.

  Licence dat není výslovně uvedená. Pro osobní prototyp to stačí, před zveřejněním v App Store je potřeba se zeptat TOPR a HZS.
- Označování „byl jsem nahoře“ a záložka Vrcholy jsou od 13. 11. 2026 pryč. Modely `PeakVisit` a `Hike` zůstávají v úložišti, aby se data ze starších verzí neztratila, jen se nezobrazují. Seznam míst je v Hledání: s prázdným dotazem „Procházet“ vrcholy, sedla, plesa, chaty… od nejvyššího.
- Body mimo cestičky (nebo režim „Kreslit volně“) se spojují rovnými čarami; délka, převýšení a profil z LIDAR mřížky v appce (`dem.bin`, ~25 m, z `dem_grid.py`). Tvarové body (malé tečky) jen tvarují čáru.
- Silnice uvnitř obrysu Tater jsou v datech jen pro plánování (kind `street`, nekreslí se – podklad je má), aby trasa mohla začít u auta.
- Import GPX (záložka Trasy nebo „Otevřít v…“ z jiné appky): stopa se zjednoduší (Douglas–Peucker, ≤ 400 bodů) a otevře v plánovači; body jde přetáhnout (podržet a táhnout), mazat, vkládat, ořezat začátek/konec a pak uložit jako trasu.
- Nic skrytého: Router spojuje body po cestách, k bodu mimo cesty vede vždy rovná čára. Když se přidá místo mimo cesty (vrchol, sedlo, skála, hřeben, žlab, svah dál než 25 m od cesty) za bod na cestě, navrhne se odbočka (`Router.approach`) a vloží se jako **viditelná tečka**, kterou jde přetáhnout nebo smazat. Stejně funguje návrat na cestu (`departure`). Do úvahy se berou i stezky, které v datech nejsou připojené k síti (mezera v OSM): připojí se v jejich skutečném konci (do 80 m), jdou se po nich a zbytek rovně. Odbočka do 30 m od bodu uživatele se nevkládá, trasa odbočí přímo z jeho bodu. Plesa, chaty, doliny… se dosahují po cestě do 400 m (jejich bod bývá uprostřed plesa).
- Hledání ignoruje velikost písmen, diakritiku, mezery i interpunkci (`searchCompact`: „krcmarovzlab“ = „Krčmárov žľab“). Mezi místy jsou i pojmenované doliny, žlaby, poľany/hale, hřebeny, skály, potoky a svahy ze ZBGIS a PRNG – na mapě jen jako popisky (vrstvy `poi-names-*`). Názvy dolin, žlebů a potoků jsou psané podél místa (vrstvy `name-line-*`, kartografická kurzíva Alegreya, prostrkaná), jako na tištěné mapě. Název je na pojmenovaném bodě, natočený ve směru spádnice (`terrain_labels.geojson`, `angle` z `data-pipeline/terrain_label_lines.py`). Spádnice se bere na vyhlazeném LIDAR terénu, tedy tudy, kudy teče voda, přes prvních 200–600 m. Není to text podél čáry, protože MapLibre by název čáry dal doprostřed kousku v každé dlaždici, tedy i daleko od místa. Text zůstává čitelný: kde dolina klesá doleva, čte se zdola. Místa bez jasného spádu (48) mají název vodorovně. Ťuknout jde jen na místa se značkou (vrchol, sedlo, pleso, chata …) a na žleby (`POIType.isSelectable`). Po ťuknutí na žleb se zvýrazní celá jeho plocha a mapa se na něj přiblíží (`terrain_areas.geojson` z `data-pipeline/terrain_areas.py`, asi 5 minut). Plocha žlebu je povodí: vyplnit prohlubně, D8 odtok a akumulace na LIDAR (12,5 m). Od bodu se jde po korytě, dokud nepřestane být strmé (< 27°) nebo nepřijde soutok, a plochou je všechno, co tam stéká. Detail žlebu neukazuje vzdálenost od cestičky, protože bod je jen někde uprostřed plochy. **Doliny, potoky, poľany/hale, hřebeny, skály a svahy jsou jen popisky.** Ťuknout na ně nejde a z hledání se jen ukáže jejich název na mapě, bez tečky a bez detailu. Registry dávají jen bod a hranice dolin nikde zveřejněné nejsou (2026-11): SHMÚ Podrobné povodia a polská MPHP10k mají povodí potoků, ne doliny, Dolinu Pięciu Stawów od Roztoki neoddělí a jižní doliny Vysokých Tater sahají do podhůří. OSM má doliny jen jako čáry. Výpočet z terénu dával špatné hranice.
- Nový bod je vždy další na konci (zpáteční cestu si uživatel skládá sám, i po už prošlém úseku). Jen pojmenované místo, které leží mezi dvěma body a ne na čáře trasy, se zeptá „vložit mezi / přidat na konec“. Tlačítko „Tam i zpět“ v panelu není (přepínač zůstává jen u starších tras, které ho mají zapnutý).

## Jazyky a názvy

- Appka je česky (zdrojový jazyk), slovensky a polsky – Apple String Catalog `ios/Tatry/Resources/Localizable.xcstrings`. Překlady se píšou do `ios/l10n/translations.py`; `python3 ios/l10n/make_catalog.py <DerivedData>/Build/Intermediates.noindex/Tatry.build/Debug-iphoneos/Tatry.build` vezme klíče, které vytáhl kompilátor (`SWIFT_EMIT_LOC_STRINGS`), a vypíše chybějící překlady. Texty v datech (`contacts.json`, `normal_routes.json`, zdroje v `meta.json`) mají `{cs, sk, pl}`.
- Názvy míst jen slovenské a polské (build.py, sekce Names): hlavní = místní název podle státu (pravopis ze ZBGIS / PRNG), vedlejší = název ve druhém jazyce; místa do 120 m od státní hranice mají oba názvy rovnocenně (`lblSK` / `lblPL`, v appce první ten v jazyce appky). Kontrola proti rejstříkům: `data-pipeline/names_report.md`. Dvakrát zmapované vrcholy/sedla (< 25 m, stejný název) se slučují.
