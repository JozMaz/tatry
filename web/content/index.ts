import type { ComponentType } from "react";
import type { Lang, Page } from "@/lib/i18n";
import AboutCs from "./about/cs";
import AboutPl from "./about/pl";
import AboutSk from "./about/sk";
import PrivacyCs from "./privacy/cs";
import PrivacyPl from "./privacy/pl";
import PrivacySk from "./privacy/sk";
import SupportCs from "./support/cs";
import SupportPl from "./support/pl";
import SupportSk from "./support/sk";
import TermsCs from "./terms/cs";
import TermsPl from "./terms/pl";
import TermsSk from "./terms/sk";

/** the text of every page in every language (one file per page and language) */
export const CONTENT: Record<Page, Record<Lang, ComponentType>> = {
  about: { cs: AboutCs, sk: AboutSk, pl: AboutPl },
  privacy: { cs: PrivacyCs, sk: PrivacySk, pl: PrivacyPl },
  terms: { cs: TermsCs, sk: TermsSk, pl: TermsPl },
  support: { cs: SupportCs, sk: SupportSk, pl: SupportPl },
};
