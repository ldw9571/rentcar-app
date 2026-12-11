-- =====================================================================
-- 0500 Storage 버킷과 정책
--   vehicle-images : 공개 읽기. {seller_id}/{vehicle_id}/파일  본인만 업로드
--   seller-vault   : 비공개. {seller_id}/파일  본인만 읽기·쓰기 (PDF, 파일당 5MB)
--   contract-docs  : 비공개. {contract_id}/... 계약 당사자만, 살아 있는(save_status='Y') 파일만
--                    고객 서명본은 {contract_id}/signed/ 아래
-- =====================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('vehicle-images', 'vehicle-images', true, 1048576, array['image/webp','image/jpeg','image/png']),
  ('seller-vault',   'seller-vault',   false, 5242880, array['application/pdf','image/jpeg','image/webp','image/png']),
  ('contract-docs',  'contract-docs',  false, 5242880, array['application/pdf','image/jpeg','image/webp','image/png'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- 계약 파일 읽기 권한: 당사자이고 파일 행이 살아 있을 때만
create or replace function app.can_read_contract_file(p_name text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.contracts c
    where c.id::text = split_part(p_name, '/', 1)
      and (c.user_id = auth.uid() or c.seller_id = auth.uid())
      and (exists (select 1 from public.contract_documents d
                   where d.contract_id = c.id and d.file_path = p_name and d.save_status = 'Y')
           or exists (select 1 from public.signed_uploads s
                      where s.contract_id = c.id and p_name = any(s.file_paths) and s.save_status = 'Y'))
  )
$$;

-- 고객이 서명본을 올릴 수 있는가: {contract_id}/signed/{user_id}/... 이고 서명 대기 중
create or replace function app.can_upload_signed(p_name text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.contracts c
    where c.id::text = split_part(p_name, '/', 1)
      and split_part(p_name, '/', 2) = 'signed'
      and split_part(p_name, '/', 3) = auth.uid()::text
      and c.user_id = auth.uid()
      and c.status in ('sent','signed_uploaded')
  )
$$;
grant execute on function app.can_read_contract_file(text), app.can_upload_signed(text) to authenticated;

-- vehicle-images
create policy "vimg upload own folder" on storage.objects for insert to authenticated
  with check (bucket_id = 'vehicle-images'
              and (storage.foldername(name))[1] = auth.uid()::text
              and app.my_role() = 'seller');

-- seller-vault
create policy "vault read own" on storage.objects for select to authenticated
  using (bucket_id = 'seller-vault' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "vault upload own" on storage.objects for insert to authenticated
  with check (bucket_id = 'seller-vault' and (storage.foldername(name))[1] = auth.uid()::text
              and app.my_role() = 'seller');

-- contract-docs (원본 복사는 send-documents Edge Function이 service role로 수행)
create policy "contract file read" on storage.objects for select to authenticated
  using (bucket_id = 'contract-docs' and app.can_read_contract_file(name));
create policy "signed upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'contract-docs' and app.can_upload_signed(name));
-- UPDATE / DELETE 정책 없음: 클라이언트는 파일을 지우거나 덮어쓸 수 없음
