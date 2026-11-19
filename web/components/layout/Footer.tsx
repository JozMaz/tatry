import { CONTACT_EMAIL } from "@/lib/site";

export function Footer() {
  return (
    <footer className="mt-5 text-center text-sm text-muted">
      © 2026 Taternik ·{" "}
      <a href={`mailto:${CONTACT_EMAIL}`} className="text-muted">
        {CONTACT_EMAIL}
      </a>
    </footer>
  );
}
