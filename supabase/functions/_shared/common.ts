// Edge Function 공통 도우미
import { createClient, type SupabaseClient, type User } from "npm:@supabase/supabase-js@2";
import postgres from "npm:postgres@3";

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export class HttpError extends Error {
  constructor(public status: number, public code: string) {
    super(code);
  }
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

/** 요청 처리기 감싸기: CORS, 에러를 JSON으로 */
export function serve(handler: (req: Request) => Promise<Response>) {
  Deno.serve(async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    try {
      return await handler(req);
    } catch (e) {
      if (e instanceof HttpError) return json({ error: e.code }, e.status);
      const msg = e instanceof Error ? e.message : String(e);
      // Postgres RAISE EXCEPTION 'CODE' 는 그대로 전달 (대문자 코드만)
      const code = /^[A-Z_]{3,}$/.test(msg) ? msg : "INTERNAL";
      console.error(e);
      return json({ error: code }, code === "INTERNAL" ? 500 : 400);
    }
  });
}

const URL = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;

/** 호출한 사용자의 권한으로 동작하는 클라이언트 (RLS 적용) */
export function userClient(req: Request): SupabaseClient {
  const auth = req.headers.get("Authorization") ?? "";
  return createClient(URL, ANON, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
}

/** service role 클라이언트 (Storage 복사·삭제용). RLS 무시 → 호출 전 권한 확인 필수 */
export function adminClient(): SupabaseClient {
  return createClient(URL, SERVICE, { auth: { persistSession: false } });
}

/** ops 스키마는 API에 노출되지 않으므로 직접 DB 연결로만 다룸 */
let _sql: ReturnType<typeof postgres> | null = null;
export function sql() {
  if (!_sql) {
    _sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, {
      max: 1,
      prepare: false,
      // count(*)(bigint)와 sum(numeric)을 문자열이 아닌 숫자로 돌려줌 (앱이 숫자로 읽음)
      types: {
        int8: { to: 20, from: [20], serialize: (x: number) => String(x), parse: (x: string) => Number(x) },
        numeric: { to: 1700, from: [1700], serialize: (x: number) => String(x), parse: (x: string) => Number(x) },
      },
    });
  }
  return _sql;
}

function decodeJwt(token: string): Record<string, unknown> {
  const part = token.split(".")[1] ?? "";
  const pad = part.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((part.length + 3) % 4);
  return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(pad), (c) => c.charCodeAt(0))));
}

/** 로그인한 사용자 확인 (토큰은 Auth 서버가 검증) */
export async function requireUser(req: Request): Promise<{ user: User; claims: Record<string, unknown> }> {
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) throw new HttpError(401, "UNAUTHORIZED");
  const { data, error } = await adminClient().auth.getUser(token);
  if (error || !data.user) throw new HttpError(401, "UNAUTHORIZED");
  return { user: data.user, claims: decodeJwt(token) };
}

/** 최고마스터: app_metadata.is_super + 2단계 인증(aal2) + ops.super_admins 등록 (+ 허용 IP) */
export async function requireSuper(req: Request): Promise<User> {
  const { user, claims } = await requireUser(req);
  if (user.app_metadata?.is_super !== true) throw new HttpError(403, "FORBIDDEN");
  if (claims.aal !== "aal2") throw new HttpError(403, "MFA_REQUIRED");
  const rows = await sql()`select allowed_ips from ops.super_admins where user_id = ${user.id}`;
  if (rows.length === 0) throw new HttpError(403, "FORBIDDEN");
  const allowed: string[] = rows[0].allowed_ips ?? [];
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
  if (allowed.length > 0 && !allowed.includes(ip)) throw new HttpError(403, "IP_NOT_ALLOWED");
  await sql()`update ops.super_admins set last_login_at = now() where user_id = ${user.id}`;
  return user;
}

/** 예약 작업(GitHub Actions) 호출: x-cron-secret 헤더 */
export function isCron(req: Request): boolean {
  const secret = Deno.env.get("CRON_SECRET");
  return !!secret && req.headers.get("x-cron-secret") === secret;
}

export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new Uint8Array(bytes));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** service role로 감사 로그 기록: SUPER/시스템 작업은 actor_kind='system', actor_id=null */
export async function auditSystem(action: string, table: string, targetId: string | null, before: unknown, after: unknown,
  orgId: string | null = null, req?: Request) {
  await sql()`insert into public.audit_logs(actor_kind, actor_id, org_id, action, target_table, target_id, before, after, ip, user_agent)
    values ('system', null, ${orgId}, ${action}, ${table}, ${targetId},
            ${before === undefined ? null : sql().json(before as never)}, ${after === undefined ? null : sql().json(after as never)},
            ${req?.headers.get("x-forwarded-for")?.split(",")[0] ?? null}, ${req?.headers.get("user-agent") ?? null})`;
}
