import { PageView } from "@/components/PageView";
import { asLang } from "@/lib/i18n";
import { pageMetadata } from "@/lib/metadata";

export async function generateMetadata({ params }: PageProps<"/[lang]/support">) {
  return pageMetadata(asLang((await params).lang), "support");
}

export default async function SupportPage({ params }: PageProps<"/[lang]/support">) {
  return <PageView lang={asLang((await params).lang)} page="support" />;
}
