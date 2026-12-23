-- =====================================================
-- 관리 화면에서 바꿀 수 있는 설정 (식대 1건당 최대 금액)
-- SQL Editor 에서 한 번 실행하세요. 기존 데이터는 그대로 남고, 여러 번 실행해도 괜찮습니다.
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
