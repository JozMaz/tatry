import "./globals.css";
import type { Metadata } from "next";
import { LANGS, pagePath } from "@/lib/i18n";

export const metadata: Metadata = { title: "Taternik" };

const NAMES = { cs: "Česky", sk: "Slovensky", pl: "Polski" } as const;

/** 404 for the whole site (each language has its own root layout, so there is no shared one) */
export default function GlobalNotFound() {
  return (
    <html lang="cs">
      <body className="grid min-h-screen place-items-center p-4 text-center">
        <div>
          <p>Stránka nenalezena · Stránka sa nenašla · Nie znaleziono strony</p>
          <p className="mt-2 space-x-3">
            {LANGS.map((l) => (
              <a key={l} href={pagePath(l, "about")}>
                {NAMES[l]}
              </a>
            ))}
          </p>
        </div>
      </body>
    </html>
  );
}
