-- =====================================================
-- 사내 신청 관리 (휴가 · 식대 · 비용) v2 - Supabase 설정 SQL
-- · 휴대폰 번호 + 비밀번호 로그인
-- · 직원이 직접 가입 → 관리자가 가입 승인
-- Supabase 대시보드 > SQL Editor 에 전체를 붙여넣고 Run 하세요.
--
-- ※ 주의: 이전 버전(v1)을 실행했다면, 아래 0번이 기존 테이블과 데이터를 지우고 새로 만듭니다.
-- =====================================================

-- 0. 이전 버전 정리
drop trigger if exists on_auth_user_created on auth.users;
drop table if exists public.requests cascade;
drop table if exists public.profiles cascade;
drop function if exists public.handle_new_user() cascade;
drop function if exists public.is_admin() cascade;

-- 1. 직원 정보
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  phone text,                       -- 국제형식 숫자 (예: 821012345678)
  name text not null default '',
  department text,
  role text not null default 'employee' check (role in ('employee', 'admin')),
  approved boolean not null default false,   -- 관리자가 가입을 승인해야 사용 가능
  created_at timestamptz not null default now()
);

-- 2. 신청서
create table public.requests (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  type text not null check (type in ('leave', 'meal', 'expense')),   -- 휴가 / 식대 / 비용

  -- 휴가용
  leave_kind text check (leave_kind in ('연차', '오전반차', '오후반차', '병가', '경조사', '기타')),
  start_date date,
  end_date date,

  -- 식대 · 비용용
  use_date date,
  amount integer check (amount >= 0),
  title text,

  reason text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  admin_comment text,
  decided_by uuid references public.profiles(id),
  decided_at timestamptz,
  created_at timestamptz not null default now(),

  constraint leave_fields check (
    type <> 'leave' or (leave_kind is not null and start_date is not null and end_date is not null and end_date >= start_date)
  ),
  constraint money_fields check (
    type = 'leave' or (use_date is not null and amount is not null and title is not null)
  )
);

create index requests_user_idx on public.requests (user_id, created_at desc);
create index requests_status_idx on public.requests (status, created_at desc);

-- 3. 가입하면 profiles 에 자동으로 한 줄 추가 (이름·부서는 가입 화면에서 입력한 값)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, phone, name, department)
  values (
    new.id,
    new.phone,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'name'), ''), coalesce(new.phone, split_part(new.email, '@', 1), '')),
    nullif(trim(new.raw_user_meta_data ->> 'department'), '')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 이미 만들어 둔 계정이 있다면 profiles 에 추가
insert into public.profiles (id, phone, name)
select id, phone, coalesce(phone, split_part(email, '@', 1), '') from auth.users
on conflict (id) do nothing;

-- 4. 권한 확인 함수
create or replace function public.is_admin()
returns boolean
language sql stable
security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin' and approved);
$$;

create or replace function public.is_active()
returns boolean
language sql stable
security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles where id = auth.uid() and approved);
$$;

-- 직원은 자기 권한(role)·승인상태(approved)를 바꿀 수 없음
-- (SQL Editor 처럼 로그인 사용자가 없는 경우는 허용 → 첫 관리자 지정용)
create or replace function public.protect_profile_fields()
returns trigger
language plpgsql
security definer set search_path = ''
as $$
begin
  if auth.uid() is not null and not public.is_admin()
     and (new.role is distinct from old.role or new.approved is distinct from old.approved or new.phone is distinct from old.phone) then
    raise exception '권한이 없습니다.';
  end if;
  return new;
end;
$$;

create trigger protect_profile_fields
  before update on public.profiles
  for each row execute function public.protect_profile_fields();

-- 관리자: 직원 비밀번호 초기화 (SMS 인증을 쓰지 않으므로 관리자가 임시 비밀번호를 정해 줌)
create or replace function public.admin_reset_password(target uuid, new_password text)
returns void
language plpgsql
security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception '관리자만 사용할 수 있습니다.';
  end if;
  if length(coalesce(new_password, '')) < 6 then
    raise exception '비밀번호는 6자 이상이어야 합니다.';
  end if;
  update auth.users
     set encrypted_password = extensions.crypt(new_password, extensions.gen_salt('bf')),
         updated_at = now()
   where id = target;
end;
$$;

-- SMS를 실제로 보내지 않는 빈 'Send SMS Hook' (휴대폰 로그인을 SMS 업체 없이 켜기 위함)
create or replace function public.send_sms_noop(event jsonb)
returns jsonb
language plpgsql
as $$
begin
  return '{}'::jsonb;
end;
$$;

-- 5. 권한
revoke execute on function public.send_sms_noop(jsonb) from public, anon, authenticated;
grant execute on function public.send_sms_noop(jsonb) to supabase_auth_admin;
revoke execute on function public.admin_reset_password(uuid, text) from public, anon;
grant execute on function public.admin_reset_password(uuid, text) to authenticated;

grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update (name, department, role, approved) on public.profiles to authenticated;
grant select, insert, update, delete on public.requests to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke all on public.profiles, public.requests from anon;   -- 로그인하지 않은 사람은 접근 불가

-- 6. 보안 정책 (Row Level Security)
alter table public.profiles enable row level security;
alter table public.requests enable row level security;

-- 직원 정보: 본인 것만 보기 (관리자는 전체)
create policy "profiles_select" on public.profiles
  for select to authenticated
  using (id = (select auth.uid()) or public.is_admin());

-- 직원 정보: 본인 이름·부서 수정 / 관리자는 전체 수정 (권한 변경은 위 트리거가 막음)
create policy "profiles_update" on public.profiles
  for update to authenticated
  using (id = (select auth.uid()) or public.is_admin())
  with check (id = (select auth.uid()) or public.is_admin());

-- 신청서: 본인 것만 보기 (관리자는 전체)
create policy "requests_select" on public.requests
  for select to authenticated
  using (user_id = (select auth.uid()) or public.is_admin());

-- 신청서: 가입 승인된 직원만, 본인 이름으로, '대기' 상태로만 작성
create policy "requests_insert" on public.requests
  for insert to authenticated
  with check (
    public.is_active()
    and user_id = (select auth.uid())
    and status = 'pending'
    and decided_by is null
    and decided_at is null
    and admin_comment is null
  );

-- 신청서: 승인/반려는 관리자만
create policy "requests_update_admin" on public.requests
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- 신청서: 본인의 '대기' 신청만 취소 (관리자는 전체 삭제 가능)
create policy "requests_delete" on public.requests
  for delete to authenticated
  using ((user_id = (select auth.uid()) and status = 'pending') or public.is_admin());

-- =====================================================
-- [첫 관리자 지정] 본인이 가입한 뒤, 본인 휴대폰 번호로 아래를 실행하세요.
-- 번호는 맨 앞 0을 빼고 82를 붙인 숫자입니다. (010-1234-5678 → 821012345678)
--
-- update public.profiles set role = 'admin', approved = true where phone = '821012345678';
-- =====================================================


-- =====================================================
-- 영수증 첨부 기능 추가 (식대 · 비용)
-- (receipts.sql 과 같은 내용입니다. schema.sql 을 처음 실행할 때 함께 적용됩니다.)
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


-- =====================================================
-- 식대 1건당 최대 금액 제한: 12,000원
-- (meal-limit.sql 과 같은 내용입니다.)
-- 금액을 바꾸려면 아래 12000 을 고치고 다시 실행하세요. (index.html 의 MEAL_MAX 도 같이)
-- =====================================================
create or replace function public.check_meal_max()
returns trigger
language plpgsql
as $$
begin
  if new.type = 'meal' and new.amount > 12000 then
    raise exception 'meal_max: 식대는 1건당 최대 12,000원까지 신청할 수 있습니다.';
  end if;
  return new;
end;
$$;

drop trigger if exists check_meal_max on public.requests;
create trigger check_meal_max
  before insert on public.requests
  for each row execute function public.check_meal_max();


-- =====================================================
-- 관리 화면에서 바꿀 수 있는 설정 (식대 1건당 최대 금액)
-- (settings.sql 과 같은 내용입니다.)
-- 처음 값은 12,000원입니다. 이후에는 웹 화면 [관리] 탭에서 바꾸세요.
-- =====================================================

-- 1. 설정 테이블
create table if not exists public.app_settings (
  key text primary key,
  value integer,                 -- 비어 있으면(null) 제한 없음
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

insert into public.app_settings (key, value) values ('meal_max', 12000)
on conflict (key) do nothing;

-- 2. 권한: 로그인한 직원은 읽기만, 수정은 관리자만
grant select on public.app_settings to authenticated;
grant update (value, updated_by, updated_at) on public.app_settings to authenticated;
revoke all on public.app_settings from anon;

alter table public.app_settings enable row level security;

drop policy if exists "settings_select" on public.app_settings;
create policy "settings_select" on public.app_settings
  for select to authenticated
  using (true);

drop policy if exists "settings_update_admin" on public.app_settings;
create policy "settings_update_admin" on public.app_settings
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin() and (value is null or value >= 0));

-- 3. 식대 한도 검사: 고정값(12000) 대신 설정 테이블의 값을 사용
create or replace function public.check_meal_max()
returns trigger
language plpgsql
security definer set search_path = ''
as $$
declare
  lim integer;
begin
  if new.type = 'meal' then
    select value into lim from public.app_settings where key = 'meal_max';
    if lim is not null and new.amount > lim then
      raise exception 'meal_max: 식대는 1건당 최대 %원까지 신청할 수 있습니다.', lim;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists check_meal_max on public.requests;
create trigger check_meal_max
  before insert on public.requests
  for each row execute function public.check_meal_max();
