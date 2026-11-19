import { PageView } from "@/components/PageView";
import { asLang } from "@/lib/i18n";
import { pageMetadata } from "@/lib/metadata";

export async function generateMetadata({ params }: PageProps<"/[lang]/privacy">) {
  return pageMetadata(asLang((await params).lang), "privacy");
}

export default async function PrivacyPage({ params }: PageProps<"/[lang]/privacy">) {
  return <PageView lang={asLang((await params).lang)} page="privacy" />;
}
