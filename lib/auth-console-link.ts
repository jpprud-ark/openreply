// Local-only fallback for magic-link sign-in without an email service.
//
// Login is email magic links only, so a fresh local copy with no Resend key
// and no SMTP server has no way in. When the instance is explicitly marked as
// local (LOCAL_MAGIC_LINK_CONSOLE=true, which scripts/local-up.sh writes into a
// generated .env) and neither email transport is configured, the link is
// printed to the server log instead of being emailed.
//
// It never turns on by itself: a production deployment without the flag keeps
// the normal behaviour (the Resend send fails loudly), so a missing key can
// never leak sign-in links into hosted logs. A configured RESEND_API_KEY or
// EMAIL_SERVER always wins over the flag.

type Env = Record<string, string | undefined>;

export function shouldLogMagicLinkToConsole(env: Env = process.env): boolean {
  if (env.EMAIL_SERVER?.trim()) return false;
  if (env.RESEND_API_KEY?.trim()) return false;
  return env.LOCAL_MAGIC_LINK_CONSOLE?.trim().toLowerCase() === "true";
}

export async function logMagicLinkToConsole({
  identifier,
  url,
}: {
  identifier: string;
  url: string;
}): Promise<void> {
  console.log(
    [
      "",
      "[auth] ============================================================",
      `[auth] Magic link for ${identifier} (local mode, no email sent):`,
      `[auth] ${url}`,
      "[auth] ============================================================",
      "",
    ].join("\n")
  );
}
