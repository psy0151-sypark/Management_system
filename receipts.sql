-- =====================================================
-- 영수증 첨부 기능 추가 (식대 · 비용)
-- 이미 schema.sql(v2)을 실행해 둔 프로젝트에서 이 파일을 한 번 실행하세요.
-- 기존 데이터는 지워지지 않습니다. 여러 번 실행해도 괜찮습니다.
-- =====================================================

-- 1. 신청서에 영수증 파일 경로 칸 추가
alter table public.requests add column if not exists receipt_paths text[];

-- 2. 영수증 저장소(비공개 버킷) 만들기: 사진·PDF만, 파일당 최대 10MB
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('receipts', 'receipts', false, 10485760, array['image/*', 'application/pdf'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- 3. 신청서 작성 규칙 갱신: 영수증은 본인 폴더의 파일만, 최대 5개
drop policy if exists "requests_insert" on public.requests;
create policy "requests_insert" on public.requests
  for insert to authenticated
  with check (
    public.is_active()
    and user_id = (select auth.uid())
    and status = 'pending'
    and decided_by is null
    and decided_at is null
    and admin_comment is null
    and coalesce(array_length(receipt_paths, 1), 0) <= 5
    and not exists (
      select 1 from unnest(coalesce(receipt_paths, '{}')) as p
      where p not like (select auth.uid())::text || '/%'
    )
  );

-- 4. 영수증 파일 보안 규칙
--    · 올리기: 승인된 직원이 본인 폴더(내 ID/...)에만
--    · 보기: 본인 파일 + 관리자는 전체
--    · 지우기: 관리자 / 본인은 '대기' 중인 신청의 파일만 (처리된 신청의 영수증은 보존)
drop policy if exists "receipts_insert" on storage.objects;
drop policy if exists "receipts_select" on storage.objects;
drop policy if exists "receipts_delete" on storage.objects;

create policy "receipts_insert" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and public.is_active()
  );

create policy "receipts_select" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'receipts'
    and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_admin())
  );

create policy "receipts_delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'receipts'
    and (
      public.is_admin()
      or (
        (storage.foldername(name))[1] = (select auth.uid())::text
        and not exists (
          select 1 from public.requests r
          where r.status <> 'pending' and storage.objects.name = any (r.receipt_paths)
        )
      )
    )
  );
