import { PageView } from "@/components/PageView";
import { asLang } from "@/lib/i18n";
import { pageMetadata } from "@/lib/metadata";

export async function generateMetadata({ params }: PageProps<"/[lang]/terms">) {
  return pageMetadata(asLang((await params).lang), "terms");
}

export default async function TermsPage({ params }: PageProps<"/[lang]/terms">) {
  return <PageView lang={asLang((await params).lang)} page="terms" />;
}
