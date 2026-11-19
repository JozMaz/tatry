import { PageView } from "@/components/PageView";
import { asLang } from "@/lib/i18n";
import { pageMetadata } from "@/lib/metadata";

export async function generateMetadata({ params }: PageProps<"/[lang]">) {
  return pageMetadata(asLang((await params).lang), "about");
}

export default async function AboutPage({ params }: PageProps<"/[lang]">) {
  return <PageView lang={asLang((await params).lang)} page="about" />;
}
