import { NextRequest, NextResponse } from "next/server";
import { auth } from "@/lib/auth";
import { API_URL } from "@/lib/api";

// Reads the GitHub OAuth access token from Better Auth's encrypted stateless
// cookie. On same-domain deployments (e.g. localhost) forwards directly to
// Rails; on split-subdomain deployments (Vercel web + Render api) returns the
// short-lived handoff payload with `Cache-Control: no-store` so the browser
// completes `POST /api/github/connect` with its HttpOnly `jokerai_session` cookie.
export async function POST(req: NextRequest) {
  try {
    const tokenResult = await auth.api.getAccessToken({
      body: { useAccountCookie: true },
      headers: req.headers,
    });

    const accessToken = tokenResult?.accessToken;
    if (!accessToken) {
      return NextResponse.json(
        { error: "Better Auth oturumunda GitHub erişim anahtarı bulunamadı. Lütfen tekrar GitHub ile bağlanın." },
        { status: 401 },
      );
    }

    const mode = req.nextUrl.searchParams.get("mode");
    if (mode === "login") {
      return NextResponse.json(
        { needs_browser_forward: true, access_token: accessToken },
        { headers: { "Cache-Control": "no-store" } },
      );
    }

    const cookieHeader = req.headers.get("cookie") || "";
    if (cookieHeader.includes("jokerai_session=")) {
      const railsRes = await fetch(`${API_URL}/api/github/connect`, {
        method: "POST",
        headers: {
          Accept: "application/json",
          "Content-Type": "application/json",
          Cookie: cookieHeader,
          Origin: req.headers.get("origin") || new URL(req.url).origin,
        },
        body: JSON.stringify({ access_token: accessToken }),
        cache: "no-store",
      });

      const data = await railsRes.json().catch(() => null);
      if (railsRes.ok) {
        return NextResponse.json(
          { connected: true, username: data?.username ?? null },
          { headers: { "Cache-Control": "no-store" } },
        );
      }
    }

    return NextResponse.json(
      { needs_browser_forward: true, access_token: accessToken },
      { headers: { "Cache-Control": "no-store" } },
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : "GitHub token senkronizasyonu başarısız";
    return NextResponse.json({ error: message }, { status: 500 });
  }
}
