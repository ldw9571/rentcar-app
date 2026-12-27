// 최고마스터 전용 API. 모든 호출은 is_super + aal2 확인 후 직접 DB 연결로 처리 (ops 스키마는 API 비노출)
// 변경 내역은 각 테이블의 감사 트리거가 actor_kind='system'으로 기록
// POST { action: '...', ...params }
import { adminClient, HttpError, json, requireSuper, serve, sql } from "../_shared/common.ts";

type P = Record<string, unknown>;
type Handler = (p: P, req: Request) => Promise<unknown>;

// 테이블별로 최고마스터가 바꿀 수 있는 컬럼
const EDITABLE: Record<string, string[]> = {
  "public.vehicle_categories": ["parent_id", "level", "name", "sort_order", "is_active"],
  "public.doc_types": ["name", "applies_to", "org_id", "requires_signature", "max_file_kb", "allowed_mime", "is_default", "sort_order", "is_active"],
  "public.organizations": ["name", "can_invite_sellers", "status"],
  "ops.document_retention": ["doc_type_id", "basis", "unit", "amount", "category_id", "org_id", "notify_days_before", "is_active"],
  "ops.commission_rules": ["name", "calc_type", "base", "rate_bp", "flat_amount", "tiers", "min_amount", "max_amount", "category_id",
    "org_id", "term_min", "term_max", "valid_from", "valid_to", "priority", "payer", "is_active"],
  "ops.report_visibility": ["can_view", "can_download", "period_start", "period_end"],
};

async function upsert(table: string, p: P) {
  const db = sql();
  const cols = EDITABLE[table].filter((c) => c in p);
  // deno-lint-ignore no-explicit-any
  const row: Record<string, any> = Object.fromEntries(cols.map((c) => {
    const v = p[c];
    return [c, v !== null && typeof v === "object" && !Array.isArray(v) ? db.json(v as never) : v];
  }));
  const [schema, name] = table.split(".");
  if (p.id) {
    if (cols.length === 0) throw new HttpError(400, "NOTHING_TO_UPDATE");
    const [r] = await db`update ${db(schema)}.${db(name)} set ${db(row, cols)} where id = ${p.id as string} returning *`;
    if (!r) throw new HttpError(404, "NOT_FOUND");
    return r;
  }
  if (table === "ops.report_visibility") throw new HttpError(400, "ID_REQUIRED");
  const [r] = await db`insert into ${db(schema)}.${db(name)} ${db(row, cols)} returning *`;
  return r;
}

const list = (table: string, order = "created_at desc") => async () => {
  const db = sql();
  const [schema, name] = table.split(".");
  return await db`select * from ${db(schema)}.${db(name)} order by ${db.unsafe(order)} limit 1000`;
};

const actions: Record<string, Handler> = {
  // ---------- 전체 현황 ----------
  "dashboard": async () => {
    const db = sql();
    const [[users], [vehicles], [contracts], [money], [storage], [dbsize]] = await Promise.all([
      db`select count(*) filter (where role='user') users, count(*) filter (where role='seller') sellers,
                count(*) filter (where role='master') masters from public.profiles where status <> 'withdrawn'`,
      db`select count(*) filter (where status='active') active, count(*) filter (where status='pending') pending,
                count(*) filter (where status='sold') sold from public.vehicles`,
      db`select count(*) filter (where status in ('verified','ended')) verified,
                count(*) filter (where status in ('sent','signed_uploaded')) in_progress,
                count(*) filter (where status='verified' and verified_at >= date_trunc('month', now())) this_month
           from public.contracts`,
      db`select coalesce(sum(commission_amount) filter (where status <> 'void'), 0) commission_total,
                coalesce(sum(commission_amount) filter (where status = 'expected'), 0) expected,
                coalesce(sum(commission_amount) filter (where status = 'paid'), 0) paid
           from ops.settlement_records`,
      db`select coalesce(sum((metadata->>'size')::bigint), 0) bytes from storage.objects`,
      db`select pg_database_size(current_database()) bytes`,
    ]);
    const orgs = await db`
      select o.id, o.name, count(c.id) filter (where c.status in ('verified','ended')) contracts,
             coalesce(sum(c.total_amount) filter (where c.status in ('verified','ended')), 0) amount
      from public.organizations o left join public.contracts c on c.org_id = o.id
      group by o.id order by contracts desc`;
    return {
      users, vehicles, contracts, money, orgs,
      usage: { storage_bytes: Number(storage.bytes), storage_limit: 1024 ** 3, db_bytes: Number(dbsize.bytes), db_limit: 500 * 1024 ** 2 },
    };
  },
  "stats.monthly": async (p) =>
    await sql()`select * from ops.monthly_statistics where ym between ${String(p.from ?? "0000-00")} and ${String(p.to ?? "9999-99")} order by ym`,

  // ---------- 조직·계정 ----------
  "orgs.list": list("public.organizations"),
  "orgs.upsert": (p) => upsert("public.organizations", p),
  "orgs.create": async (p) => {
    const db = sql();
    return await db.begin(async (tx) => {
      const [org] = await tx`insert into public.organizations(name, can_invite_sellers)
                             values (${String(p.name)}, ${Boolean(p.can_invite_sellers)}) returning *`;
      const [inv] = await tx`insert into public.invitations(kind, org_id, target_phone)
                             values ('master', ${org.id}, ${p.target_phone ? String(p.target_phone).replace(/\D/g, "") : null})
                             returning code, expires_at`;
      return { org, master_invite: inv };
    });
  },
  "invite.master": async (p) =>
    (await sql()`insert into public.invitations(kind, org_id, target_phone) values ('master', ${String(p.org_id)},
                 ${p.target_phone ? String(p.target_phone).replace(/\D/g, "") : null}) returning code, expires_at`)[0],
  "invite.seller": async (p) =>
    (await sql()`insert into public.invitations(kind, org_id, team_id, preset, target_phone) values ('seller', ${String(p.org_id)},
                 ${(p.team_id as string) ?? null}, ${String(p.preset ?? "normal")},
                 ${p.target_phone ? String(p.target_phone).replace(/\D/g, "") : null}) returning code, expires_at`)[0],
  "invite.user_code": async (p) =>
    (await sql()`insert into public.invitations(kind, max_uses, expires_at)
                 values ('user_code', ${Number(p.max_uses ?? 100)}, now() + make_interval(days => ${Number(p.expires_days ?? 30)}))
                 returning code, expires_at, max_uses`)[0],
  "invite.list": async () => await sql()`select * from public.invitations order by created_at desc limit 500`,
  "users.list": async (p) => await sql()`
    select p.*, o.name org_name from public.profiles p left join public.organizations o on o.id = p.org_id
    where (${(p.role as string) ?? null}::text is null or p.role = ${(p.role as string) ?? null})
      and (${(p.org_id as string) ?? null}::uuid is null or p.org_id = ${(p.org_id as string) ?? null})
      and (${(p.q as string) ?? null}::text is null or p.name ilike '%' || ${(p.q as string) ?? ""} || '%' or p.phone like '%' || ${(p.q as string) ?? ""} || '%')
    order by p.created_at desc limit 500`,
  // USER ↔ SELLER 전환 (이력은 그대로)
  "users.set_role": async (p) => {
    const db = sql();
    const role = String(p.role);
    if (!["user", "seller"].includes(role)) throw new HttpError(400, "BAD_ROLE");
    return await db.begin(async (tx) => {
      if (role === "seller") {
        if (!p.org_id) throw new HttpError(400, "ORG_REQUIRED");
        await tx`update public.profiles set role = 'seller', org_id = ${String(p.org_id)}, team_id = ${(p.team_id as string) ?? null}
                 where user_id = ${String(p.user_id)} and role in ('user','seller')`;
        await tx`insert into public.seller_profiles(user_id, org_id) values (${String(p.user_id)}, ${String(p.org_id)})
                 on conflict (user_id) do update set org_id = excluded.org_id`;
      } else {
        await tx`update public.profiles set role = 'user', org_id = null, team_id = null, preset = 'normal'
                 where user_id = ${String(p.user_id)} and role = 'seller'`;
      }
      return (await tx`select * from public.profiles where user_id = ${String(p.user_id)}`)[0];
    });
  },
  "users.set_status": async (p) => {
    if (!["active", "suspended", "withdrawn"].includes(String(p.status))) throw new HttpError(400, "BAD_STATUS");
    return (await sql()`update public.profiles set status = ${String(p.status)} where user_id = ${String(p.user_id)} returning *`)[0];
  },

  // ---------- 카테고리·구분값·보관 기간 ----------
  "categories.list": list("public.vehicle_categories", "level, sort_order"),
  "categories.upsert": (p) => upsert("public.vehicle_categories", p),
  "doc_types.list": list("public.doc_types", "sort_order"),
  "doc_types.upsert": (p) => upsert("public.doc_types", p),
  "retention.list": list("ops.document_retention"),
  "retention.upsert": (p) => upsert("ops.document_retention", p),
  "retention.candidates": async (p) => await sql()`select * from ops.retention_candidates(${Number(p.ahead_days ?? 7)}) order by due_at`,
  // 삭제 예정 파일 일괄 내려받기: 10분짜리 서명 URL 목록 (ZIP은 콘솔에서 묶음)
  "retention.download_urls": async (p) => {
    const rows = await sql()`select bucket, unnest(file_paths) path from ops.retention_candidates(${Number(p.ahead_days ?? 7)})`;
    const st = adminClient().storage;
    const out = [];
    for (const r of rows) {
      const { data } = await st.from(r.bucket).createSignedUrl(r.path, 600);
      if (data) out.push({ path: r.path, url: data.signedUrl });
    }
    return out;
  },
  "contracts.hold": async (p) =>
    (await sql()`update public.contracts set retention_hold = ${Boolean(p.hold)} where id = ${String(p.contract_id)} returning id, retention_hold`)[0],

  // ---------- 서류 ----------
  "docs.deleted": async (p) => await sql()`
    select 'contract_documents' tbl, id, contract_id, doc_type_id, name, deleted_at, deleted_by_kind, delete_reason, purged_at
      from public.contract_documents where save_status = 'N'
    union all
    select 'signed_uploads', id, contract_id, doc_type_id, null, deleted_at, deleted_by_kind, delete_reason, purged_at
      from public.signed_uploads where save_status = 'N'
    order by deleted_at desc nulls last limit ${Number(p.limit ?? 200)}`,
  "docs.restore": async (p) => {
    await sql()`select public.doc_restore(${String(p.table)}, ${String(p.id)}::uuid)`;
    return { ok: true };
  },
  "docs.bulk_preview": async (p) =>
    (await sql()`select * from public.doc_bulk_preview(${String(p.doc_type_id)}::uuid, ${(p.ended_before as string) ?? null}::date,
                 ${(p.org_id as string) ?? null}::uuid)`)[0],
  "docs.bulk_delete": async (p) =>
    ({ count: (await sql()`select public.doc_bulk_soft_delete(${String(p.doc_type_id)}::uuid, ${(p.ended_before as string) ?? null}::date,
                 ${(p.org_id as string) ?? null}::uuid, ${String(p.reason ?? "최고마스터 일괄 삭제")}) n`)[0].n }),

  // ---------- 공개 설정·가입 정책·시스템 설정 ----------
  "report_visibility.list": list("ops.report_visibility", "role, item"),
  "report_visibility.update": (p) => upsert("ops.report_visibility", p),
  "signup_policy.list": async () => await sql()`select * from ops.signup_policy`,
  "signup_policy.update": async (p) => {
    if (!["open", "invite_only", "closed"].includes(String(p.mode))) throw new HttpError(400, "BAD_MODE");
    return (await sql()`update ops.signup_policy set mode = ${String(p.mode)}, updated_at = now()
                        where target = ${String(p.target)} returning *`)[0];
  },
  "settings.list": async () => await sql()`select * from ops.system_settings order by key`,
  "settings.update": async (p) => {
    const db = sql();
    return (await db`insert into ops.system_settings(key, value) values (${String(p.key)}, ${db.json(p.value as never)})
                     on conflict (key) do update set value = excluded.value, updated_at = now() returning *`)[0];
  },

  // ---------- 수익 ----------
  "commission.list": list("ops.commission_rules"),
  "commission.upsert": (p) => upsert("ops.commission_rules", p),
  // 계약 하나에 어떤 규칙이 적용되는지 미리 계산
  "commission.preview": async (p) => {
    const db = sql();
    const [rule] = await db`select * from ops.pick_commission_rule(${String(p.contract_id)}::uuid) where id is not null`;
    const [calc] = rule
      ? await db`select * from ops.compute_commission((select r from ops.commission_rules r where r.id = ${rule.id}),
                                                      (select c from public.contracts c where c.id = ${String(p.contract_id)}))`
      : [null];
    return { rule: rule ?? null, calc };
  },
  // 기간이 겹치는 같은 조건 규칙 경고
  "commission.overlaps": async () => await sql()`
    select a.id a_id, a.name a_name, b.id b_id, b.name b_name
    from ops.commission_rules a join ops.commission_rules b on a.id < b.id
    where a.is_active and b.is_active
      and a.org_id is not distinct from b.org_id and a.category_id is not distinct from b.category_id
      and a.term_min is not distinct from b.term_min and a.term_max is not distinct from b.term_max
      and daterange(a.valid_from, coalesce(a.valid_to, 'infinity'::date), '[]') && daterange(b.valid_from, coalesce(b.valid_to, 'infinity'::date), '[]')`,
  "settlements.list": async (p) => await sql()`
    select s.*, c.org_id, c.seller_id, c.total_amount, c.verified_at
    from ops.settlement_records s join public.contracts c on c.id = s.contract_id
    where (${(p.status as string) ?? null}::text is null or s.status = ${(p.status as string) ?? null})
    order by s.created_at desc limit 1000`,
  // 예정 → 확정 → 지급, 무효
  "settlements.set_status": async (p) => {
    const next = String(p.status);
    const allowed: Record<string, string[]> = { expected: ["confirmed", "void"], confirmed: ["paid", "void"], paid: [], void: [] };
    const db = sql();
    const [s] = await db`select status from ops.settlement_records where id = ${String(p.id)}`;
    if (!s) throw new HttpError(404, "NOT_FOUND");
    if (!allowed[s.status].includes(next)) throw new HttpError(400, "BAD_TRANSITION");
    return (await db`update ops.settlement_records set status = ${next},
                     confirmed_at = case when ${next} = 'confirmed' then now() else confirmed_at end,
                     paid_at = case when ${next} = 'paid' then now() else paid_at end
                     where id = ${String(p.id)} returning *`)[0];
  },

  // ---------- 감사 로그·리뷰 ----------
  "audit.search": async (p) => await sql()`
    select * from public.audit_logs
    where (${(p.table as string) ?? null}::text is null or target_table = ${(p.table as string) ?? null})
      and (${(p.target_id as string) ?? null}::uuid is null or target_id = ${(p.target_id as string) ?? null})
      and (${(p.org_id as string) ?? null}::uuid is null or org_id = ${(p.org_id as string) ?? null})
      and (${(p.log_action as string) ?? null}::text is null or action = ${(p.log_action as string) ?? null})
      and created_at >= coalesce(${(p.from as string) ?? null}::timestamptz, '-infinity')
      and created_at <= coalesce(${(p.to as string) ?? null}::timestamptz, 'infinity')
    order by created_at desc limit ${Math.min(Number(p.limit ?? 200), 1000)}`,
  "reviews.hide": async (p) =>
    (await sql()`update public.reviews set is_hidden = ${Boolean(p.hidden)} where id = ${String(p.id)} returning *`)[0],
};

serve(async (req) => {
  await requireSuper(req);
  const body = (await req.json()) as P;
  const fn = actions[String(body.action)];
  if (!fn) throw new HttpError(400, "UNKNOWN_ACTION");
  return json({ data: await fn(body, req) });
});
