# Tatry API (backend)

Server appky Taternik: účty a záloha / synchronizace uložených tras mezi zařízeními (iOS, později Android).
Cloudflare Workers + databáze D1 (v EU), e-maily přes Resend. Appka funguje i bez účtu, trasy jsou pak jen v telefonu.

## Co umí

| Endpoint | Co dělá |
|---|---|
| `POST /v1/auth/apple` | Sign in with Apple – `{ identityToken, authorizationCode?, nonce }` (nonce = surová hodnota, appka poslala Applu její SHA-256 hex) |
| `POST /v1/auth/google` | Google – `{ idToken, nonce }` (ID token OAuth klienta appky) |
| `POST /v1/auth/register` | e-mail + heslo → 202, na e-mail přijde 6místný kód. Heslo: aspoň 8 znaků, velké písmeno, číslice |
| `POST /v1/auth/verify` | `{ email, code }` → přihlášeno |
| `POST /v1/auth/login` | `{ email, password }` → přihlášeno, nebo 403 `email_not_verified` (pošle nový kód) |
| `POST /v1/auth/resend` | nový ověřovací kód (nejvýš 1× za minutu) |
| `POST /v1/auth/password/forgot` | kód pro nové heslo (i pro účet z Apple / Google) |
| `POST /v1/auth/password/reset` | `{ email, code, password }` → nové heslo, ostatní zařízení odhlášena |
| `POST /v1/auth/logout` | ukončí přihlášení tohoto zařízení |
| `GET /v1/me` | účet: e-mail, způsoby přihlášení, počet tras |
| `DELETE /v1/account` | smaže účet i všechny trasy (a zruší přihlášení u Applu, jak Apple vyžaduje) |
| `PUT /v1/devices` | notifikace: `{ token, platform, environment, lang, topics: { avalancheLevel, avalancheBulletin, closures } }`; vše vypnuté = zařízení se zapomene. Bez účtu. |
| `POST /v1/devices/test` | zkušební notifikace na dané zařízení |
| `POST /v1/routes/sync` | `{ cursor, changes: [{ id, updatedAt, deleted?, data? }] }` → `{ cursor, more, routes }` |

Přihlášení = náhodný token (`Authorization: Bearer …`); v databázi je jen jeho SHA-256. Odpovědi s chybou: `{ "error": "kód" }`.

**Jeden účet na e-mail.** Přihlášení přes Apple / Google s ověřeným e-mailem, který už má ověřený účet, se přihlásí do něj. Neověřená registrace se nepřipojí nikdy (jinak by šlo „zabrat“ cizí adresu dřív, než se majitel přihlásí přes Google). Apple / Google e-mail ověřují samy, ověřovací kód je jen u registrace e-mailem.

**Kódy z e-mailu:** 6 číslic, platí 15 minut, 5 pokusů, uložené jen jako hash. Odpovědi na `resend` / `forgot` neprozradí, jestli adresa existuje.

**Hesla:** scrypt (N = 2¹⁴, r = 8, p = 5 – parametry OWASP, které se vejdou do paměti Workeru), porovnání v konstantním čase.

**Synchronizace tras:** appka pošle změněné trasy (nejvýš 100 v jednom požadavku) a dostane všechno, co se změnilo od jejího `cursor` (`rev` roste s každou změnou). Vyhrává novější změna (`updatedAt` z telefonu, budoucí čas se ořízne na +5 min); kdo prohrál, dostane zpět verzi ze serveru. Smazaná trasa zůstává jako záznam `deleted`, aby se o tom dozvěděla ostatní zařízení. `data` je JSON trasy z appky, server ho neřeší (jen velikost ≤ 256 kB):

```json
{ "v": 1, "name": "Rysy", "createdAt": 1731488400000, "allowUnmarked": false, "outAndBack": false,
  "points": [{ "id": "…", "lat": 49.1794, "lon": 20.0881, "poiID": "…", "name": "Rysy", "free": false, "shape": false, "direct": false }] }
```

**Co server ukládá:** e-mail (u Apple jen pokud ho uživatel sdílí, často anonymní `@privaterelay.appleid.com`), hash hesla, ID od Apple / Google, Apple refresh token (jen kvůli zrušení přihlášení při smazání účtu), trasy. Žádná jména ani polohy mimo uložené trasy.

## Notifikace

Uživatel si je zapíná v appce (Nastavení → Upozornění, výchozí stav vypnuto, povolení iOS se žádá až u prvního zapnutí). Server zná jen push adresu zařízení, jazyk a zvolená témata (`devices`), žádný účet.

Každých 15 minut (cron) `src/notify.ts`:
- **lavinový stupeň:** stáhne předpovědi HZS a TOPR (dnes a zítra, stejné soubory jako appka). Když se změní nejvyšší platný stupeň, pošle zprávu;
- **nová předpověď:** když vyjde novější publikace. Na stejný den pošle „Aktualizovaná“;
- **zimní uzávěry:** kalendář `src/closures.json` z dat appky (`data-pipeline/export_closures.py`, krok `closures` v `update_all.py`). Zpráva přijde večer před začátkem (od 18 h) a ráno po konci (od 8 h), každá jen jednou.

Od 22 do 7 h se nic neposílá, změny z noci přijdou ráno. První běh si stav jen zapamatuje. Co už bylo oznámeno, je v `notify_state`. Zařízení, které Apple odmítne (410 / BadDeviceToken), se smaže.

Odesílá se přes APNs (`src/push.ts`): token je ES256 JWT podepsaný klíčem `APNS_KEY_ID` / `APNS_PRIVATE_KEY` (Apple Developer → Keys → APNs, zvlášť od klíče pro Sign in with Apple), topic `APNS_TOPIC`. Vývojové buildy používají sandbox, buildy z App Store produkci. APNs chce HTTP/2, nasazený Worker ho má přes proxy Cloudflare, `wrangler dev` ne. Lokálně se proto notifikace neodešlou, testy používají falešný APNs.

## Lokálně

```sh
cd backend
npm install
cp .dev.vars.example .dev.vars      # lokální nastavení (necommituje se)
npm run db:migrate:local            # tabulky v lokální D1 (.wrangler/)
npm run dev                         # http://localhost:8787, poslouchá i v síti (pro iPhone na stejné Wi-Fi)
npm test                            # testy v prostředí Workers (vlastní lokální D1)
npm run check                       # TypeScript
```

Bez `RESEND_API_KEY` v `.dev.vars` se e-maily neposílají, ale vypíšou do konzole `npm run dev` (i s kódem).
`npm run dev:remote` spustí Worker proti datům v Cloudflare (účet z `.env`, viz Nasazení).

**Appka proti lokálnímu serveru:** `ios/Config/Local.xcconfig.example` → `ios/Config/Local.xcconfig` s adresou Macu
(`TATRY_API_URL = http:/$()/192.168.x.y:8787`), pak build appky. iPhone se při prvním spojení zeptá na místní síť.

## Nasazení

Běží na **https://api.taternik.app** (vlastní doména Workeru; stará adresa `tatry-api.joz-maz-work.workers.dev` zatím zůstává kvůli starším buildům appky), databáze D1 `tatry` je v EU (od 13. 11. 2026). Poprvé se nasazovalo s prázdnými tajnými hodnotami (`wrangler deploy --secrets-file` – nový Worker bez nich nejde nasadit); dokud nejsou doplněné, neposílají se e-maily a smazání účtu nezruší přihlášení u Applu.

1. Účet Cloudflare: `cp .env.example .env` a do `.env` token jen pro tento projekt (dash.cloudflare.com → My Profile → API Tokens → šablona „Edit Cloudflare Workers“ + oprávnění Account · D1 · Edit) a ID účtu. Skripty `npm run deploy` / `npm run cf -- …` ho použijí přednostně před `CLOUDFLARE_API_TOKEN` ze shellu (`scripts/wrangler.sh`). Bez `.env` jde i `npx wrangler login`, pokud v shellu žádný token není.
2. Tajné hodnoty (každou zvlášť, wrangler se na hodnotu zeptá):
   - `npm run cf -- secret put RESEND_API_KEY` – resend.com → API Keys.
   - `npm run cf -- secret put APPLE_KEY_ID` a `npm run cf -- secret put APPLE_PRIVATE_KEY` – developer.apple.com → Certificates, IDs & Profiles → Keys → **+** → Sign in with Apple (Configure: App ID `app.tatry.Tatry`) → stáhnout `.p8`; ID klíče a celý obsah souboru.
3. `wrangler.jsonc` → `vars`:
   - `MAIL_FROM` – odesílatel na doméně ověřené v Resend (Resend → Domains, DNS záznamy). `onboarding@resend.dev` posílá jen na adresu majitele účtu Resend.
   - `GOOGLE_CLIENT_IDS` – Google Cloud Console → APIs & Services → OAuth consent screen (název Tatry, rozsahy `openid`, `email`) → Credentials → Create OAuth client ID → iOS, bundle ID `app.tatry.Tatry`. Totéž ID do `ios/Config/Tatry.xcconfig` (`TATRY_GOOGLE_CLIENT_ID`). Později sem přibudou ID pro Android.
4. `npm run deploy` – migrace D1 (databáze se při prvním nasazení vytvoří sama, v EU) a nasazení Workeru. Adresu Workeru dát do `ios/Config/Tatry.xcconfig` (`TATRY_API_URL`).

Limity: přihlašovací endpointy 10 požadavků / min z jedné IP, synchronizace 30 / 10 s na účet (Workers rate limiting).

## Obrázky v e-mailu

`public/mail/icon.png` (ikona appky, 112 px) a `public/mail/skyline.png` – silueta Vysokých Tater od jihu (Kriváň … Kežmarský štít) spočítaná z LIDAR mřížky: `data-pipeline/mail_skyline.py`. Worker je servíruje jako statické soubory, šablona je v `src/mail.ts` (cs / sk / pl, světlý i tmavý režim).
