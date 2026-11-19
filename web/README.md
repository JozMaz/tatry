# Web taternik.app

Statické stránky appky Taternik česky, slovensky a polsky: o appce, zásady ochrany osobních údajů, podmínky použití a podpora. Běží jako Cloudflare Worker jen se statickými soubory, na stejném účtu jako API.

| Adresa | Co je tam |
|---|---|
| `/` | česká stránka o appce; prohlížeč nastavený slovensky nebo polsky přesměruje na `/sk/` nebo `/pl/` |
| `/{cs,sk,pl}/` | o appce |
| `/{cs,sk,pl}/privacy/` | zásady ochrany osobních údajů (odkaz z appky a z App Store Connect) |
| `/{cs,sk,pl}/terms/` | podmínky použití |
| `/{cs,sk,pl}/support/` | podpora (adresa podpory v App Store Connect) |

Appka na tyto adresy odkazuje z Nastavení (`SettingsView`), proto se nesmí měnit.

Texty jsou v `build.py` a z nich se generuje `public/`. Ikona a silueta Tater se kopírují z `backend/public/mail`. Nahoře v `build.py` je správce údajů, kontaktní e-mail a datum účinnosti, které je potřeba změnit při každé změně zásad nebo podmínek.

**Zásady musí odpovídat skutečnosti:** co ukládá server (`backend/migrations`), na které servery se appka připojuje a co je v `ios/Tatry/PrivacyInfo.xcprivacy` a v odpovědích App Privacy v App Store Connect.

```sh
python3 -I web/build.py                                   # → web/public
cd web/public && python3 -m http.server 8000              # náhled na http://localhost:8000
cd backend && sh scripts/wrangler.sh deploy -c ../web/wrangler.jsonc   # nasazení (účet z backend/.env)
```
