// E-mails of the app Taternik (sent through Resend): the verification code after registration and the
// code for a new password. One template in the app's colours with the High Tatras skyline in the header.
// The code is only inside the message – not in the subject nor in the preview a phone shows in the
// notification. The images travel with the e-mail (inline, cid:), so they show even where remote
// images are blocked.

import { HttpError, logError, type Deps, type Lang } from "./util";

export type CodeKind = "verify" | "reset";

interface Mail {
  to: string;
  subject: string;
  html: string;
  text: string;
  /** inline images: Resend fetches `path` and attaches it under `content_id` (referenced as cid:…) */
  attachments: { path: string; filename: string; content_id: string; content_type: string }[];
}

export async function sendMail(mail: Mail, env: Env, deps: Deps): Promise<void> {
  if (!env.RESEND_API_KEY) {
    // local development without a Resend key: the code is printed to the `npm run dev` console instead
    if (env.MAIL_DEV_LOG === "1") {
      console.log(JSON.stringify({ message: "dev mail (not sent)", to: mail.to, subject: mail.subject, text: mail.text }));
      return;
    }
    throw new HttpError(503, "mail_not_configured");
  }
  const res = await deps.fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: env.MAIL_FROM, to: [mail.to], subject: mail.subject, html: mail.html, text: mail.text, attachments: mail.attachments }),
  });
  if (!res.ok) {
    logError("resend failed", `HTTP ${res.status}: ${(await res.text()).slice(0, 300)}`);
    throw new HttpError(502, "mail_failed");
  }
}

const copy: Record<Lang, Record<CodeKind, { subject: string; title: string; lead: string; preheader: string }> & { valid: string; ignore: string; tagline: string; yourCode: string }> = {
  cs: {
    verify: { subject: "Taternik – ověřovací kód", title: "Ověř svůj e-mail", lead: "Pro dokončení registrace zadej v appce Taternik tento kód:", preheader: "Dokonči registraci v appce Taternik. Kód najdeš uvnitř e-mailu." },
    reset: { subject: "Taternik – kód pro nové heslo", title: "Nové heslo", lead: "Pro nastavení nového hesla zadej v appce Taternik tento kód:", preheader: "Nastav si nové heslo v appce Taternik. Kód najdeš uvnitř e-mailu." },
    valid: "Kód platí 15 minut.",
    ignore: "Nečekáš tento e-mail? Pak ho ignoruj – bez kódu se k účtu nikdo nedostane.",
    tagline: "Taternik · mapa, trasy a bezpečnost v Tatrách",
    yourCode: "Tvůj kód",
  },
  sk: {
    verify: { subject: "Taternik – overovací kód", title: "Over svoj e-mail", lead: "Na dokončenie registrácie zadaj v aplikácii Taternik tento kód:", preheader: "Dokonči registráciu v aplikácii Taternik. Kód nájdeš v e-maile." },
    reset: { subject: "Taternik – kód pre nové heslo", title: "Nové heslo", lead: "Na nastavenie nového hesla zadaj v aplikácii Taternik tento kód:", preheader: "Nastav si nové heslo v aplikácii Taternik. Kód nájdeš v e-maile." },
    valid: "Kód platí 15 minút.",
    ignore: "Nečakáš tento e-mail? Tak ho ignoruj – bez kódu sa k účtu nikto nedostane.",
    tagline: "Taternik · mapa, trasy a bezpečnosť v Tatrách",
    yourCode: "Tvoj kód",
  },
  pl: {
    verify: { subject: "Taternik – kod weryfikacyjny", title: "Potwierdź swój e-mail", lead: "Aby dokończyć rejestrację, wpisz w aplikacji Taternik ten kod:", preheader: "Dokończ rejestrację w aplikacji Taternik. Kod znajdziesz w wiadomości." },
    reset: { subject: "Taternik – kod do zmiany hasła", title: "Nowe hasło", lead: "Aby ustawić nowe hasło, wpisz w aplikacji Taternik ten kod:", preheader: "Ustaw nowe hasło w aplikacji Taternik. Kod znajdziesz w wiadomości." },
    valid: "Kod jest ważny 15 minut.",
    ignore: "Nie spodziewasz się tej wiadomości? Zignoruj ją – bez kodu nikt nie uzyska dostępu do konta.",
    tagline: "Taternik · mapa, szlaki i bezpieczeństwo w Tatrach",
    yourCode: "Twój kod",
  },
};

/** after the preview text: invisible characters that fill the phone's preview, so nothing after it shows */
const previewStop = "&#847;&zwnj;&nbsp;".repeat(90);

/** `assets` = where the Worker serves public/ (icon + skyline), e.g. https://api.taternik.app – Resend fetches them from there */
export function codeMail(to: string, kind: CodeKind, code: string, lang: Lang, assets: string): Mail {
  const t = copy[lang];
  const k = t[kind];
  const spaced = `${code.slice(0, 3)} ${code.slice(3)}`;
  const font = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
  const mono = "'SF Mono',SFMono-Regular,Menlo,Consolas,'Liberation Mono',monospace";
  const html = `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<title>${esc(k.subject)}</title>
<style>
  @media (prefers-color-scheme: dark) {
    .bg { background: #121614 !important; }
    .card { background: #1C2320 !important; }
    .text { color: #E9ECEA !important; }
    .muted { color: #9FA9A4 !important; }
    .codebox { background: #22302A !important; border-color: #33473E !important; color: #FFFFFF !important; }
    .rule { border-color: #2C3833 !important; }
  }
  @media (max-width: 480px) {
    .pad { padding-left: 22px !important; padding-right: 22px !important; }
    .code { font-size: 30px !important; letter-spacing: 5px !important; }
  }
</style>
</head>
<body class="bg" style="margin:0;padding:0;background:#ECEFEC;-webkit-text-size-adjust:100%;">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;">${esc(k.preheader)}${previewStop}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" class="bg" style="background:#ECEFEC;">
  <tr><td align="center" style="padding:32px 12px;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:520px;">
      <tr><td style="background:#1F5E4A;border-radius:18px 18px 0 0;padding:0;">
        <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
          <td class="pad" style="padding:26px 0 0 32px;vertical-align:middle;"><img src="cid:taternik-icon" width="44" height="44" alt="Taternik" style="display:block;border:0;border-radius:10px;"></td>
          <td style="padding:26px 0 0 12px;vertical-align:middle;font-family:${font};font-size:22px;line-height:28px;font-weight:700;color:#FFFFFF;">Taternik</td>
        </tr></table>
        <img src="cid:taternik-skyline" width="520" alt="" style="display:block;width:100%;height:auto;border:0;margin-top:12px;">
      </td></tr>
      <tr><td class="card pad" style="background:#FFFFFF;border-radius:0 0 18px 18px;padding:30px 32px 28px;">
        <h1 class="text" style="margin:0 0 10px;font-family:${font};font-size:24px;line-height:30px;font-weight:700;color:#1B2420;">${esc(k.title)}</h1>
        <p class="text" style="margin:0 0 22px;font-family:${font};font-size:16px;line-height:24px;color:#33403A;">${esc(k.lead)}</p>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
          <td align="center" class="codebox" style="background:#F1F6F3;border:1px solid #D3E2DA;border-radius:14px;padding:18px 12px;">
            <span class="code text" style="font-family:${mono};font-size:36px;line-height:42px;font-weight:700;letter-spacing:8px;color:#1F5E4A;">${spaced}</span>
          </td>
        </tr></table>
        <p class="muted" style="margin:14px 0 0;font-family:${font};font-size:14px;line-height:20px;color:#6B7671;text-align:center;">${esc(t.valid)}</p>
        <hr class="rule" style="border:0;border-top:1px solid #E3E8E5;margin:26px 0 18px;">
        <p class="muted" style="margin:0;font-family:${font};font-size:13px;line-height:19px;color:#6B7671;">${esc(t.ignore)}</p>
      </td></tr>
      <tr><td align="center" style="padding:18px 12px 0;font-family:${font};font-size:12px;line-height:18px;color:#8A938F;" class="muted">${esc(t.tagline)}</td></tr>
    </table>
  </td></tr>
</table>
</body>
</html>`;
  // plain text: the code only after the explanation, never in the first lines a preview shows
  const text = `${k.title}\n\n${k.lead.replace(/:$/, ".")} ${t.valid}\n\n${t.ignore}\n\n${t.yourCode}:\n\n    ${spaced}\n\n— ${t.tagline}\n`;
  const attachments = [
    { path: `${assets}/mail/icon.png`, filename: "taternik.png", content_id: "taternik-icon", content_type: "image/png" },
    { path: `${assets}/mail/skyline.png`, filename: "tatry.png", content_id: "taternik-skyline", content_type: "image/png" },
  ];
  return { to, subject: k.subject, html, text, attachments };
}

function esc(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}
