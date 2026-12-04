import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/lib/db/client", () => ({ prisma: {} }));

import {
  dmImageUrlSchema,
  normalizeDmImageUrl,
  resolveDmImageUrl,
} from "@/lib/campaigns/dm-image";
import { sendDirectImage as metaSendDirectImage } from "@/lib/meta/client";
import {
  ImageAttachmentUnsupportedError,
  sendDirectImage,
} from "@/lib/instagram/send-messages";
import {
  logMagicLinkToConsole,
  shouldLogMagicLinkToConsole,
} from "@/lib/auth-console-link";

describe("campaign image URL", () => {
  it.each([
    "",
    null,
    undefined,
    "/devocionais/elevacao.png",
    "https://cdn.example.com/oracao.png",
  ])("accepts %s", (value) => {
    expect(dmImageUrlSchema.safeParse(value).success).toBe(true);
  });

  it.each([
    "devocionais/elevacao.png",
    "//evil.example.com/x.png",
    "javascript:alert(1)",
    "ftp://example.com/x.png",
    "/with space.png",
  ])("rejects %s", (value) => {
    expect(dmImageUrlSchema.safeParse(value).success).toBe(false);
  });

  it("stores blank values as null and trims the rest", () => {
    expect(normalizeDmImageUrl("   ")).toBeNull();
    expect(normalizeDmImageUrl(undefined)).toBeNull();
    expect(normalizeDmImageUrl(" /a.png ")).toBe("/a.png");
  });

  it("resolves a path against the current public URL", () => {
    expect(
      resolveDmImageUrl(
        "/devocionais/elevacao.png",
        "https://abc-def.trycloudflare.com/"
      )
    ).toBe("https://abc-def.trycloudflare.com/devocionais/elevacao.png");
  });

  it("keeps an absolute URL as is and returns null for nothing usable", () => {
    expect(resolveDmImageUrl("https://cdn.example.com/a.png", "https://x")).toBe(
      "https://cdn.example.com/a.png"
    );
    expect(resolveDmImageUrl("", "https://x")).toBeNull();
    expect(resolveDmImageUrl("not a url", "https://x")).toBeNull();
  });
});

describe("sending the image", () => {
  const fetchMock = vi.fn();

  beforeEach(() => {
    fetchMock.mockReset().mockResolvedValue(
      new Response(
        JSON.stringify({ recipient_id: "user_1", message_id: "mid_1" })
      )
    );
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("posts an image attachment with payload.url", async () => {
    await metaSendDirectImage(
      "ig_token",
      "ig_1",
      "user_1",
      "https://x.example/a.png"
    );

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toMatch(/^https:\/\/graph\.instagram\.com\/v[\d.]+\/ig_1\/messages$/);
    expect(JSON.parse(init.body)).toEqual({
      recipient: { id: "user_1" },
      message: {
        attachment: { type: "image", payload: { url: "https://x.example/a.png" } },
      },
    });
    expect(init.headers.Authorization).toBe("Bearer ig_token");
  });

  it("goes to graph.facebook.com for a Unified login token", async () => {
    await sendDirectImage({
      context: {
        provider: "META",
        accessToken: "unified_token",
        instagramId: "ig_1",
        unifiedLogin: true,
      },
      instagramAccountId: "ig_1",
      userId: "user_1",
      imageUrl: "https://x.example/a.png",
    });

    expect(fetchMock.mock.calls[0][0]).toMatch(
      /^https:\/\/graph\.facebook\.com\/v[\d.]+\/ig_1\/messages$/
    );
  });

  it("refuses Zernio connections without calling any provider", async () => {
    await expect(
      sendDirectImage({
        context: {
          provider: "ZERNIO",
          apiKey: "k",
          accountId: "a",
          instagramId: "ig_1",
        },
        instagramAccountId: "ig_1",
        userId: "user_1",
        imageUrl: "https://x.example/a.png",
      })
    ).rejects.toBeInstanceOf(ImageAttachmentUnsupportedError);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe("local magic link in the console", () => {
  it("is off unless the instance is explicitly local", () => {
    expect(shouldLogMagicLinkToConsole({})).toBe(false);
    expect(shouldLogMagicLinkToConsole({ RESEND_API_KEY: "" })).toBe(false);
    expect(
      shouldLogMagicLinkToConsole({ LOCAL_MAGIC_LINK_CONSOLE: "true" })
    ).toBe(true);
  });

  it("never replaces a configured email transport", () => {
    expect(
      shouldLogMagicLinkToConsole({
        LOCAL_MAGIC_LINK_CONSOLE: "true",
        RESEND_API_KEY: "re_live",
      })
    ).toBe(false);
    expect(
      shouldLogMagicLinkToConsole({
        LOCAL_MAGIC_LINK_CONSOLE: "true",
        EMAIL_SERVER: "smtps://u:p@mail.example.com:465",
      })
    ).toBe(false);
  });

  it("prints the link", async () => {
    const log = vi.spyOn(console, "log").mockImplementation(() => {});
    try {
      await logMagicLinkToConsole({
        identifier: "me@example.com",
        url: "https://x.example/api/auth/callback/resend?token=t",
      });
      expect(log.mock.calls[0][0]).toContain(
        "https://x.example/api/auth/callback/resend?token=t"
      );
    } finally {
      log.mockRestore();
    }
  });
});
