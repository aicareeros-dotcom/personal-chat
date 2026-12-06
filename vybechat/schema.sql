-- MULTI-USER PERSONAL CHAT
-- Run once in Supabase SQL Editor. No fixed email addresses are needed.
-- Enable Email provider in Authentication. Keep email confirmation ON for real users.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  display_name text not null default '',
  last_seen_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  direct_key text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.conversation_participants (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (conversation_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content_type text not null check(content_type in ('text','image','video','audio')),
  body text,
  storage_path text,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint message_content_check check (
    (content_type='text' and body is not null and storage_path is null)
    or (content_type<>'text' and body is null and storage_path is not null)
  )
);

create index if not exists messages_conversation_created_idx on public.messages(conversation_id,created_at);
create index if not exists participants_user_idx on public.conversation_participants(user_id);

-- Automatically create a profile when a user registers.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=public
as $$
begin
  insert into public.profiles(id,email,display_name)
  values(new.id,lower(new.email),coalesce(new.raw_user_meta_data->>'display_name',split_part(new.email,'@',1)))
  on conflict(id) do update set email=excluded.email;
  return new;
end; $$;

drop trigger if exists on_auth_user_created_personal_chat on auth.users;
create trigger on_auth_user_created_personal_chat
after insert on auth.users
for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_participants enable row level security;
alter table public.messages enable row level security;

-- SECURITY DEFINER helper avoids recursive RLS checks on participant membership.
create or replace function public.is_conversation_member(target_conversation uuid, target_user uuid default auth.uid())
returns boolean language sql stable security definer set search_path=public
as $$
  select exists(
    select 1 from public.conversation_participants p
    where p.conversation_id=target_conversation and p.user_id=target_user
  );
$$;
revoke all on function public.is_conversation_member(uuid,uuid) from public;
grant execute on function public.is_conversation_member(uuid,uuid) to authenticated;

-- Profiles are not publicly readable; exact email lookup goes through a restricted RPC.
create policy "users read own or chat partner profiles" on public.profiles for select to authenticated
using(id=auth.uid() or exists(
  select 1 from public.conversation_participants mine
  where mine.user_id=profiles.id
    and public.is_conversation_member(mine.conversation_id,auth.uid())
));
create policy "users update own profile" on public.profiles for update to authenticated
using(id=auth.uid()) with check(id=auth.uid());

create policy "participants read conversations" on public.conversations for select to authenticated
using(public.is_conversation_member(id,auth.uid()));

create policy "participants read participant rows" on public.conversation_participants for select to authenticated
using(user_id=auth.uid() or public.is_conversation_member(conversation_id,auth.uid()));

create policy "participants read messages" on public.messages for select to authenticated
using(public.is_conversation_member(messages.conversation_id,auth.uid()));

create policy "participants send own messages" on public.messages for insert to authenticated
with check(sender_id=auth.uid() and public.is_conversation_member(messages.conversation_id,auth.uid()));

-- Read receipts are changed only through a narrow RPC, not arbitrary client UPDATEs.
create or replace function public.mark_conversation_read(target_conversation uuid)
returns void language plpgsql security definer set search_path=public
as $$
begin
  if auth.uid() is null or not public.is_conversation_member(target_conversation,auth.uid()) then
    raise exception 'Not a conversation participant';
  end if;
  update public.messages
    set read_at=now()
    where conversation_id=target_conversation
      and sender_id<>auth.uid()
      and read_at is null;
end; $$;
revoke all on function public.mark_conversation_read(uuid) from public;
grant execute on function public.mark_conversation_read(uuid) to authenticated;

create policy "sender deletes own messages" on public.messages for delete to authenticated
using(sender_id=auth.uid() and public.is_conversation_member(messages.conversation_id,auth.uid()));

-- Search only an exact registered email. Email addresses are exposed only to logged-in users through this function.
create or replace function public.search_users_by_email(search_email text)
returns table(id uuid,email text,display_name text,last_seen_at timestamptz)
language sql security definer set search_path=public
as $$
  select p.id,p.email,p.display_name,p.last_seen_at
  from public.profiles p
  where auth.uid() is not null
    and lower(p.email)=lower(trim(search_email))
    and p.id<>auth.uid()
  limit 1;
$$;
revoke all on function public.search_users_by_email(text) from public;
grant execute on function public.search_users_by_email(text) to authenticated;

-- Create or reuse a one-to-one conversation and add exactly its two participants.
create or replace function public.create_direct_conversation(target_user uuid)
returns uuid language plpgsql security definer set search_path=public
as $$
declare a text; b text; k text; cid uuid;
begin
  if auth.uid() is null then raise exception 'Please log in first'; end if;
  if target_user is null or target_user=auth.uid() then raise exception 'Choose another user'; end if;
  if not exists(select 1 from public.profiles where id=target_user) then raise exception 'User not found'; end if;
  a:=least(auth.uid()::text,target_user::text);
  b:=greatest(auth.uid()::text,target_user::text);
  k:=a||':'||b;
  insert into public.conversations(direct_key) values(k)
  on conflict(direct_key) do update set direct_key=excluded.direct_key
  returning id into cid;
  insert into public.conversation_participants(conversation_id,user_id)
  values(cid,auth.uid()),(cid,target_user)
  on conflict do nothing;
  return cid;
end; $$;
revoke all on function public.create_direct_conversation(uuid) from public;
grant execute on function public.create_direct_conversation(uuid) to authenticated;

-- Private media bucket: 45 MB per file. Only conversation participants can access its files.
insert into storage.buckets(id,name,public,file_size_limit)
values('chat-media','chat-media',false,47185920)
on conflict(id) do update set public=false,file_size_limit=47185920;

create policy "participants read chat media" on storage.objects for select to authenticated
using(bucket_id='chat-media' and public.is_conversation_member((storage.foldername(name))[1]::uuid,auth.uid()));
create policy "participants upload chat media" on storage.objects for insert to authenticated
with check(bucket_id='chat-media' and public.is_conversation_member((storage.foldername(name))[1]::uuid,auth.uid()));
create policy "uploader deletes own media" on storage.objects for delete to authenticated
using(bucket_id='chat-media' and (storage.foldername(name))[2]=auth.uid()::text);

-- Enable Postgres changes for live messages.
do $$ begin
  alter publication supabase_realtime add table public.messages;
exception when duplicate_object then null;
when others then raise notice 'If needed, enable public.messages under Database > Replication.';
end $$;

-- Restrict private Realtime topics to users who belong to that conversation.
create policy "conversation members receive realtime" on realtime.messages
for select to authenticated
using (
  split_part(realtime.topic(),':',1)='conversation'
  and public.is_conversation_member(split_part(realtime.topic(),':',2)::uuid,auth.uid())
);
create policy "conversation members send realtime" on realtime.messages
for insert to authenticated
with check (
  split_part(realtime.topic(),':',1)='conversation'
  and public.is_conversation_member(split_part(realtime.topic(),':',2)::uuid,auth.uid())
);
