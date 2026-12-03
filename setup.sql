-- ============================================================
--  우리의 교환일기 · Supabase 설정
--  ⚠️ 실행하기 전에 아래 이메일을 Authentication → Users 에서 만든
--     "공용 계정" 이메일로 바꿔 주세요! (공용 비밀번호 방식)
-- ============================================================

-- 1) 일기장에 들어올 수 있는 계정 (공용 계정 이메일 하나)
create table if not exists public.allowed_emails (email text primary key);
insert into public.allowed_emails (email) values
  ('공용계정이메일@example.com')
on conflict do nothing;
alter table public.allowed_emails enable row level security;   -- 웹에서는 아무도 이 목록을 읽거나 고칠 수 없어요

-- 2) 일기·댓글·설정을 저장하는 칸
create table if not exists public.docs (
  collection text not null,              -- entries(일기) / comments(댓글) / meta(제목·이름 등)
  id         text not null,
  data       jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  primary key (collection, id)
);

-- 3) 로그인한 사람이 두 분 중 한 명인지 확인하는 함수
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.allowed_emails
    where lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );
$$;
grant execute on function public.is_member() to authenticated;

-- 4) 두 분만 읽고 쓸 수 있게 잠그기
alter table public.docs enable row level security;
drop policy if exists "members read"   on public.docs;
drop policy if exists "members insert" on public.docs;
drop policy if exists "members update" on public.docs;
drop policy if exists "members delete" on public.docs;
create policy "members read"   on public.docs for select to authenticated using (public.is_member());
create policy "members insert" on public.docs for insert to authenticated with check (public.is_member());
create policy "members update" on public.docs for update to authenticated using (public.is_member()) with check (public.is_member());
create policy "members delete" on public.docs for delete to authenticated using (public.is_member());

-- 5) 일기 일부만 고칠 때 쓰는 함수 (예: 사진 하나 지우기)
create or replace function public.doc_merge(p_collection text, p_id text, p_patch jsonb) returns void
language sql security invoker set search_path = public as $$
  update public.docs set data = data || p_patch where collection = p_collection and id = p_id;
$$;
grant execute on function public.doc_merge(text, text, jsonb) to authenticated;

-- 6) 친구가 일기를 쓰면 내 화면에도 바로 뜨게 하기 (실시간)
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; end $$;

-- 7) 사진 보관함 (비공개)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', false, 10485760, array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do nothing;
drop policy if exists "members read photos"   on storage.objects;
drop policy if exists "members upload photos" on storage.objects;
drop policy if exists "members delete photos" on storage.objects;
create policy "members read photos"   on storage.objects for select to authenticated using (bucket_id = 'photos' and public.is_member());
create policy "members upload photos" on storage.objects for insert to authenticated with check (bucket_id = 'photos' and public.is_member());
create policy "members delete photos" on storage.objects for delete to authenticated using (bucket_id = 'photos' and public.is_member());

-- 8) 자동 깨우기(GitHub)가 매일 부르는 아주 가벼운 함수
create or replace function public.ping() returns timestamptz language sql as $$ select now() $$;
grant execute on function public.ping() to anon, authenticated;

-- 끝! "Success. No rows returned" 가 나오면 성공이에요.
