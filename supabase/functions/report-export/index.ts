// 보고서 CSV 다운로드: 공개 설정의 can_download를 따로 확인하고 감사 로그를 남김
// POST { from: 'YYYY-MM-DD', to: 'YYYY-MM-DD', item: 'count'|'amount'|'per_seller'|'full' }  (MASTER·SELLER JWT)
import { corsHeaders, HttpError, requireUser, serve, sql, userClient } from "../_shared/common.ts";

function toCsv(rows: Record<string, unknown>[]): string {
  if (rows.length === 0) return "";
  const cols = Object.keys(rows[0]);
  const esc = (v: unknown) => {
    const s = v === null || v === undefined ? "" : typeof v === "object" ? JSON.stringify(v) : String(v);
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  return [cols.join(","), ...rows.map((r) => cols.map((c) => esc(r[c])).join(","))].join("\n");
}

serve(async (req) => {
  const { user } = await requireUser(req);
  const { from, to, item = "count" } = await req.json();
  const db = sql();
  const [p] = await db`select role, org_id from public.profiles where user_id = ${user.id} and status = 'active'`;
  if (!p || !["master", "seller"].includes(p.role)) throw new HttpError(403, "FORBIDDEN");
  const [rv] = await db`
    select can_download from ops.report_visibility
    where role = ${p.role} and item in (${item}, 'full') and (org_id = ${p.org_id} or org_id is null)
    order by (item = ${item}) desc, org_id nulls last limit 1`;
  if (!rv?.can_download) throw new HttpError(403, "DOWNLOAD_NOT_ALLOWED");

  const { data, error } = await userClient(req).rpc("report_contracts", { p_from: from, p_to: to, p_item: item });
  if (error) throw new Error(error.message);
  const d = (data as { data: unknown }).data;
  const rows = Array.isArray(d) ? d as Record<string, unknown>[] : [d as Record<string, unknown>];

  await db`insert into public.audit_logs(actor_kind, actor_id, org_id, action, target_table, after)
           values (${p.role}, ${user.id}, ${p.org_id}, 'report_export', 'report_contracts',
                   ${db.json({ from, to, item, rows: rows.length })})`;

  return new Response("﻿" + toCsv(rows), {
    headers: {
      ...corsHeaders,
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="report_${item}_${from}_${to}.csv"`,
    },
  });
});
