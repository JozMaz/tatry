# Web taternik.app

Stránky appky Taternik česky, slovensky a polsky: o appce, zásady ochrany osobních údajů, podmínky použití a podpora. Next.js (App Router) s Tailwindem a pnpm. Stránky se při buildu vyrenderují do statického HTML (`output: "export"` → `out/`), které servíruje Cloudflare Worker `taternik-web` bez serverového kódu, na stejném účtu jako API.

| Adresa | Co je tam |
|---|---|
| `/` | česká stránka o appce; prohlížeč nastavený slovensky nebo polsky, který přijde zvenku, přesměruje na `/sk/` nebo `/pl/` |
| `/{cs,sk,pl}/` | o appce |
| `/{cs,sk,pl}/privacy/` | zásady ochrany osobních údajů (odkaz z appky a z App Store Connect) |
| `/{cs,sk,pl}/terms/` | podmínky použití |
| `/{cs,sk,pl}/support/` | podpora (adresa podpory v App Store Connect) |

Appka na tyto adresy odkazuje z Nastavení (`ios/Tatry/Views/SettingsView.swift`), proto se nesmí měnit.

## Struktura

```
app/globals.css          všechny barvy (a zaoblení, písmo, šířka) jako pojmenované tokeny, světlý i tmavý režim
app/[lang]/…             stránky v jazyce z adresy; layout je kořenový, aby měl <html lang> správný jazyk
app/(home)/              „/“ s vlastním kořenovým layoutem (česky + přesměrování podle jazyka prohlížeče)
app/global-not-found.tsx 404 pro celý web
components/layout/       rámec stránky: hlavička se siluetou Tater, přepínač jazyků, odkazy, patička
components/ui/           malé stavební kameny: nadpisy, odstavce, seznamy, e-mail, telefon
content/{stránka}/{jazyk}.tsx   texty: jeden soubor na stránku a jazyk
lib/i18n.ts              jazyky, stránky, adresy, společné texty (názvy stránek)
lib/site.ts              správce údajů, kontaktní e-mail, datum účinnosti zásad a podmínek
```

Komponenty používají jen názvy barev z `globals.css` (`bg-page`, `bg-card`, `text-ink`, `text-muted`, `bg-brand`, `text-on-brand`, `text-link`, `bg-sos`, `border-sos-line`), nikdy hex hodnoty. Barvy odpovídají e-mailům appky (`backend/src/mail.ts`).

**Zásady musí odpovídat skutečnosti:** co ukládá server (`backend/migrations`), na které servery se appka připojuje a co je v `ios/Tatry/PrivacyInfo.xcprivacy` a v odpovědích App Privacy v App Store Connect. Při každé změně zásad nebo podmínek změň datum v `lib/site.ts`.

## Příkazy

```sh
cd web
pnpm install
pnpm dev          # http://localhost:3000
pnpm build        # → out/
pnpm lint
pnpm run deploy   # build + nasazení (ne „pnpm deploy“ – to je vestavěný příkaz pnpm)
                  # na taternik.app (účet Cloudflare z backend/.env)
```

Tahle verze Next.js má oproti starším změny, viz `AGENTS.md` a dokumentaci v `node_modules/next/dist/docs/`.
