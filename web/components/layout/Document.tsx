import type { ReactNode } from "react";

/** <html> and <body> of a root layout (each language has its own root layout, so <html lang> is right) */
export function Document({ lang, children }: { lang: string; children: ReactNode }) {
  return (
    <html lang={lang}>
      <body>{children}</body>
    </html>
  );
}
