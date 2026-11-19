import { PageView } from "@/components/PageView";
import { pageMetadata } from "@/lib/metadata";

export const metadata = pageMetadata("cs", "about");

export default function HomePage() {
  return <PageView lang="cs" page="about" />;
}
