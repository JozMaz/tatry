import { CONTACT_EMAIL } from "@/lib/site";

/** the contact address as a mailto link */
export function Mail() {
  return <a href={`mailto:${CONTACT_EMAIL}`}>{CONTACT_EMAIL}</a>;
}
