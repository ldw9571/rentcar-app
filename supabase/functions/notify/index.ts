// notifications INSERT → FCM 푸시
// Supabase Dashboard > Database > Webhooks 에서 public.notifications INSERT 시 이 함수를 호출하도록 등록
//   (헤더 x-cron-secret: CRON_SECRET). 시크릿 FCM_SERVICE_ACCOUNT(서비스 계정 JSON)가 없으면 기록만 남고 푸시는 생략
import { HttpError, isCron, json, serve, sql } from "../_shared/common.ts";

let cachedToken: { token: string; exp: number } | null = null;

function b64url(data: Uint8Array | string): string {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function googleAccessToken(sa: { client_email: string; private_key: string }): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.exp > now + 60) return cachedToken.token;
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({
    iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${header}.${claim}`)));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${header}.${claim}.${b64url(sig)}`,
    }),
  });
  const j = await res.json();
  cachedToken = { token: j.access_token, exp: now + 3500 };
  return j.access_token;
}

serve(async (req) => {
  if (!isCron(req)) throw new HttpError(403, "FORBIDDEN");
  const payload = await req.json();
  const n = payload.record ?? payload;
  const saRaw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!saRaw) return json({ skipped: "FCM_SERVICE_ACCOUNT not set" });

  const db = sql();
  const [pref] = await db`select coalesce((notification_settings->>'push')::boolean, true) push
                          from public.profiles where user_id = ${n.user_id}`;
  if (pref && pref.push === false) return json({ skipped: "push off" });
  const tokens = await db`select token from public.device_tokens where user_id = ${n.user_id}`;
  if (tokens.length === 0) return json({ sent: 0 });

  const sa = JSON.parse(saRaw);
  const access = await googleAccessToken(sa);
  let sent = 0;
  for (const { token } of tokens) {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: n.title, body: n.body },
          data: Object.fromEntries(Object.entries({ kind: n.kind, ...(n.data ?? {}) }).map(([k, v]) => [k, String(v)])),
          android: { priority: "high" },
        },
      }),
    });
    if (res.ok) sent++;
    else if (res.status === 404 || res.status === 400) await db`delete from public.device_tokens where token = ${token}`;
  }
  return json({ sent });
});
