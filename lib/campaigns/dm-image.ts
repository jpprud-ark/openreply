import { z } from "zod";

// A campaign's optional image, sent as an attachment after the reveal message.
//
// Two forms are accepted:
// - an absolute http(s) URL, used as is;
// - a path on this app, such as `/devocionais/elevacao.png`, resolved against
//   NEXTAUTH_URL when the image is sent. A path keeps working when the public
//   URL changes (a tunnel that gets a new address on every start, a new
//   domain), because nothing about the host is stored on the campaign.
//
// Meta downloads the image itself, so whatever it resolves to must be publicly
// reachable over HTTPS.

const MAX_LENGTH = 2000;
const APP_PATH = /^\/(?!\/)\S*$/;

export const dmImageUrlSchema = z
  .union([
    z.literal(""),
    z
      .string()
      .max(MAX_LENGTH)
      .regex(APP_PATH, "Use a full https URL or a path that starts with /"),
    z
      .string()
      .max(MAX_LENGTH)
      .url()
      .refine((value) => /^https?:\/\//i.test(value), {
        message: "Use a full https URL or a path that starts with /",
      }),
  ])
  .optional()
  .nullable();

/** What to store for a submitted value: trimmed, and null when blank. */
export function normalizeDmImageUrl(
  value: string | null | undefined
): string | null {
  const trimmed = value?.trim();
  return trimmed ? trimmed : null;
}

/**
 * The absolute URL to hand Meta for a stored value, or null when the campaign
 * has no image or the value cannot be turned into a URL.
 */
export function resolveDmImageUrl(
  value: string | null | undefined,
  baseUrl: string
): string | null {
  const stored = normalizeDmImageUrl(value);
  if (!stored) return null;
  try {
    if (APP_PATH.test(stored)) {
      return new URL(stored, baseUrl.replace(/\/+$/, "") + "/").toString();
    }
    const url = new URL(stored);
    return url.protocol === "https:" || url.protocol === "http:"
      ? url.toString()
      : null;
  } catch {
    return null;
  }
}
