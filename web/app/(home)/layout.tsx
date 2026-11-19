import "../globals.css";
import { Document } from "@/components/layout/Document";
import { LangRedirect } from "@/components/layout/LangRedirect";

// "/" has its own root layout: the page is in Czech, and a Slovak or Polish browser is sent on to /sk/ or /pl/
// (the script is first in <body>, so it runs before the page shows)
export default function HomeLayout({ children }: LayoutProps<"/">) {
  return (
    <Document lang="cs">
      <LangRedirect />
      {children}
    </Document>
  );
}
