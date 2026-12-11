// 보관 기간이 지난 서류·사진 파일을 Storage에서 실제로 지우고 DB에는 purged_at·해시만 남김
// 호출: GitHub Actions 매일 04:00 KST (x-cron-secret) 또는 최고마스터
// POST { dry_run?: boolean }                       → 보관 기간 만료분
// POST { doc_type_id, now: true, dry_run? }        → 최고마스터 "지금 영구 삭제": 그 구분값의 삭제(N)된 파일
import { adminClient, HttpError, isCron, json, requireSuper, serve, sql } from "../_shared/common.ts";

type Target = { tbl: string; id: string; bucket: string; file_paths: string[]; size_bytes: number | null };

serve(async (req) => {
  const body = await req.json().catch(() => ({}));
  const cron = isCron(req);
  if (!cron) await requireSuper(req);
  if (body.now && cron) throw new HttpError(403, "FORBIDDEN");

  const db = sql();
  let targets: Target[];
  if (body.now) {
    if (!body.doc_type_id) throw new HttpError(400, "BAD_REQUEST");
    targets = await db<Target[]>`
      select 'contract_documents' tbl, id, 'contract-docs' bucket, array[file_path] file_paths, size_bytes
        from public.contract_documents where doc_type_id = ${body.doc_type_id} and save_status = 'N' and purged_at is null and file_path is not null
      union all
      select 'signed_uploads', id, 'contract-docs', file_paths, size_bytes
        from public.signed_uploads where doc_type_id = ${body.doc_type_id} and save_status = 'N' and purged_at is null
      union all
      select 'vehicle_images', id, 'vehicle-images', array_remove(array[path, thumb_path], null), size_bytes
        from public.vehicle_images where doc_type_id = ${body.doc_type_id} and save_status = 'N' and purged_at is null and path is not null`;
  } else {
    targets = await db<Target[]>`select tbl, id, bucket, file_paths, size_bytes from ops.retention_candidates(0)`;
  }

  const totalBytes = targets.reduce((s, t) => s + Number(t.size_bytes ?? 0), 0);
  if (body.dry_run) return json({ count: targets.length, total_bytes: totalBytes, targets });

  const storage = adminClient().storage;
  let purged = 0;
  const failed: string[] = [];
  for (const t of targets) {
    const paths = (t.file_paths ?? []).filter(Boolean);
    if (paths.length > 0) {
      const { error } = await storage.from(t.bucket).remove(paths);
      if (error) {
        failed.push(t.id);
        continue;
      }
    }
    await db`select ops.mark_purged(${t.tbl}, ${t.id}::uuid)`;
    purged++;
  }
  return json({ purged, failed, total_bytes: totalBytes });
});
