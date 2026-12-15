-- VYBECHAT chat workspace setup (additive and safe to re-run).
-- Run in Supabase Dashboard > SQL Editor. Never put service_role keys in browser files.

begin;

-- Core tables are created only if missing; existing VYBECHAT tables are extended.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  username text,
  avatar_path text,
  created_at timestamptz not null default now()
);
create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
create table if not exists public.conversation_participants (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key(conversation_id,user_id)
);
create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content text not null default '',
  media_path text,
  media_type text,
  created_at timestamptz not null default now()
);

alter table public.profiles add column if not exists display_name text;
alter table public.profiles add column if not exists username text;
alter table public.profiles add column if not exists avatar_path text;
alter table public.conversations add column if not exists updated_at timestamptz not null default now();
alter table public.conversations add column if not exists created_by uuid references auth.users(id) on delete set null;
alter table public.conversation_participants add column if not exists user_id uuid references auth.users(id) on delete cascade;
alter table public.messages add column if not exists content text not null default '';
alter table public.messages add column if not exists media_path text;
alter table public.messages add column if not exists media_type text;
alter table public.messages add column if not exists created_at timestamptz not null default now();

create unique index if not exists profiles_username_lower_uidx on public.profiles(lower(username)) where username is not null;
create index if not exists messages_conversation_created_idx on public.messages(conversation_id,created_at);
create index if not exists participants_user_idx on public.conversation_participants(user_id,conversation_id);

create or replace function public.is_conversation_member(p_conversation_id uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.conversation_participants cp where cp.conversation_id=p_conversation_id and cp.user_id=auth.uid()); $$;

-- Create a profile for every newly registered auth user and keep signup metadata.
create or replace function public.handle_new_vybechat_user()
returns trigger language plpgsql security definer set search_path=public
as $$
begin
  insert into public.profiles(id,display_name,username)
  values(new.id,coalesce(new.raw_user_meta_data->>'display_name','VYBECHAT Member'),lower(new.raw_user_meta_data->>'username'))
  on conflict(id) do update set
    display_name=coalesce(excluded.display_name,public.profiles.display_name),
    username=coalesce(excluded.username,public.profiles.username);
  return new;
end; $$;
drop trigger if exists on_auth_user_created_vybechat on auth.users;
create trigger on_auth_user_created_vybechat after insert on auth.users for each row execute procedure public.handle_new_vybechat_user();

create or replace function public.bump_conversation_updated_at()
returns trigger language plpgsql security definer set search_path=public
as $$ begin update public.conversations set updated_at=now() where id=new.conversation_id; return new; end; $$;
drop trigger if exists messages_bump_conversation_updated_at on public.messages;
create trigger messages_bump_conversation_updated_at after insert on public.messages for each row execute procedure public.bump_conversation_updated_at();

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_participants enable row level security;
alter table public.messages enable row level security;

drop policy if exists "profiles visible to authenticated users" on public.profiles;
create policy "profiles visible to authenticated users" on public.profiles for select to authenticated using(true);
drop policy if exists "users insert own profile" on public.profiles;
create policy "users insert own profile" on public.profiles for insert to authenticated with check(id=auth.uid());
drop policy if exists "users update own profile" on public.profiles;
create policy "users update own profile" on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());

drop policy if exists "members read conversations" on public.conversations;
create policy "members read conversations" on public.conversations for select to authenticated using(public.is_conversation_member(id) or created_by=auth.uid());
drop policy if exists "signed in users create conversations" on public.conversations;
create policy "signed in users create conversations" on public.conversations for insert to authenticated with check(true);

drop policy if exists "members read participants" on public.conversation_participants;
create policy "members read participants" on public.conversation_participants for select to authenticated using(public.is_conversation_member(conversation_id));
drop policy if exists "users add themselves or peer to new chat" on public.conversation_participants;
create policy "users add themselves or peer to new chat" on public.conversation_participants for insert to authenticated with check(
  user_id=auth.uid() or public.is_conversation_member(conversation_id)
);

drop policy if exists "members read messages" on public.messages;
create policy "members read messages" on public.messages for select to authenticated using(public.is_conversation_member(conversation_id));
drop policy if exists "members send own messages" on public.messages;
create policy "members send own messages" on public.messages for insert to authenticated with check(sender_id=auth.uid() and public.is_conversation_member(conversation_id));

-- Private media bucket. Signed URLs are generated by the app after membership is checked.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('chat-media','chat-media',false,52428800,array['image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm','video/quicktime'])
on conflict(id) do update set public=false,file_size_limit=52428800;
drop policy if exists "chat media upload own folder" on storage.objects;
create policy "chat media upload own folder" on storage.objects for insert to authenticated with check(bucket_id='chat-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "chat media read by signed in members" on storage.objects;
create policy "chat media read by signed in members" on storage.objects for select to authenticated using(bucket_id='chat-media' and (
  (storage.foldername(name))[1]=auth.uid()::text
  or exists(select 1 from public.profiles p where p.avatar_path=name)
  or ((storage.foldername(name))[2] ~* '^[0-9a-f-]{36}$' and exists(select 1 from public.conversation_participants cp where cp.conversation_id=((storage.foldername(name))[2])::uuid and cp.user_id=auth.uid()))
));
drop policy if exists "chat media delete own folder" on storage.objects;
create policy "chat media delete own folder" on storage.objects for delete to authenticated using(bucket_id='chat-media' and (storage.foldername(name))[1]=auth.uid()::text);

-- WebRTC call coordination (media itself is peer-to-peer).
create table if not exists public.call_sessions (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  caller_id uuid not null references auth.users(id) on delete cascade,
  callee_id uuid not null references auth.users(id) on delete cascade,
  call_type text not null check(call_type in ('audio','video')),
  status text not null default 'ringing' check(status in ('ringing','accepted','rejected','ended','missed')),
  created_at timestamptz not null default now(), ended_at timestamptz,
  constraint call_sessions_distinct_users check(caller_id<>callee_id)
);
create table if not exists public.call_signals (
  id bigint generated by default as identity primary key,
  call_id uuid not null references public.call_sessions(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  signal_type text not null check(signal_type in ('offer','answer','ice-candidate','hangup')),
  payload jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
alter table public.call_sessions enable row level security;
alter table public.call_signals enable row level security;
drop policy if exists "call participants read sessions" on public.call_sessions;
create policy "call participants read sessions" on public.call_sessions for select to authenticated using(auth.uid() in (caller_id,callee_id) and public.is_conversation_member(conversation_id));
drop policy if exists "members start calls" on public.call_sessions;
create policy "members start calls" on public.call_sessions for insert to authenticated with check(caller_id=auth.uid() and public.is_conversation_member(conversation_id) and exists(select 1 from public.conversation_participants cp where cp.conversation_id=call_sessions.conversation_id and cp.user_id=call_sessions.callee_id));
drop policy if exists "call participants update sessions" on public.call_sessions;
create policy "call participants update sessions" on public.call_sessions for update to authenticated using(auth.uid() in (caller_id,callee_id)) with check(auth.uid() in (caller_id,callee_id));
drop policy if exists "call participants read signals" on public.call_signals;
create policy "call participants read signals" on public.call_signals for select to authenticated using(exists(select 1 from public.call_sessions cs where cs.id=call_id and auth.uid() in (cs.caller_id,cs.callee_id)));
drop policy if exists "call participants send signals" on public.call_signals;
create policy "call participants send signals" on public.call_signals for insert to authenticated with check(sender_id=auth.uid() and exists(select 1 from public.call_sessions cs where cs.id=call_id and auth.uid() in (cs.caller_id,cs.callee_id)));

-- Enable Realtime for chat tables when not already present.
do $$ begin
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='messages') then alter publication supabase_realtime add table public.messages; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='conversation_participants') then alter publication supabase_realtime add table public.conversation_participants; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='call_sessions') then alter publication supabase_realtime add table public.call_sessions; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='call_signals') then alter publication supabase_realtime add table public.call_signals; end if;
end $$;

commit;
