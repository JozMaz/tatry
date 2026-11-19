import type { Lang } from "./i18n";

export const SITE_URL = "https://taternik.app";

/** who runs the app – the controller under GDPR; keep in sync with App Store Connect */
export const CONTROLLER_NAME = "Jozue Dan Mazur";
export const CONTACT_EMAIL = "podpora@taternik.app";

/** the date the privacy policy and the terms apply from – change it with every change of their text */
export const EFFECTIVE: Record<Lang, string> = {
  cs: "19. 11. 2026",
  sk: "19. 11. 2026",
  pl: "19.11.2026",
};
