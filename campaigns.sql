-- Mind's Palace 0.4.55: cloud-only campaigns and atomic GM transfer; run in Supabase SQL Editor.
begin;
create table if not exists public.mp_shared_campaigns (
 id uuid primary key default gen_random_uuid(), name text not null check(length(name) between 1 and 120),
 creator uuid not null references auth.users(id) on delete cascade,
 invite uuid not null unique default gen_random_uuid()
);
create table if not exists public.mp_shared_members (
 campaign uuid not null references public.mp_shared_campaigns(id) on delete cascade,
 account uuid not null references auth.users(id) on delete cascade,
 role text not null check(role in ('gm','player')), primary key(campaign,account)
);
create table if not exists public.mp_shared_entries (
 id uuid primary key default gen_random_uuid(), campaign uuid not null references public.mp_shared_campaigns(id) on delete cascade,
 kind text not null check(kind in ('pc','npc','session','group_note','gm_note','reveal','encounter','roll')),
 author uuid not null references auth.users(id) on delete cascade,
 parent uuid, visible boolean not null default false, payload jsonb not null default '{}'::jsonb,
 revision integer not null default 1, updated_at timestamptz not null default now()
);
create index if not exists mp_shared_members_account on public.mp_shared_members(account);
create index if not exists mp_shared_entries_campaign on public.mp_shared_entries(campaign,kind);
alter table public.mp_shared_campaigns enable row level security;
alter table public.mp_shared_members enable row level security;
alter table public.mp_shared_entries enable row level security;
revoke all on public.mp_shared_campaigns,public.mp_shared_members,public.mp_shared_entries from public, anon, authenticated;
-- Live-linked sheets: the original owner row is canonical. No direct table access for campaign members.
alter table public.mp_shared_entries add column if not exists shared_fields text[] not null default '{}';
-- Existing private PC copies remain private until a GM or owner explicitly approves visibility.
create or replace function public.mp_campaign432_source(k text, u uuid, sid text) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v jsonb; begin
 if k='pc' then select payload into v from public.mp_characters where owner=u and id::text=sid;
 elsif k='npc' then select payload into v from public.mp_npcs where owner=u and id::text=sid; end if;
 return v;
end $$;
revoke all on function public.mp_campaign432_source(text,uuid,text) from public,anon,authenticated;
create or replace function public.mp_campaign432_view(a public.mp_shared_entries, u uuid, r text) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare j jsonb:=to_jsonb(a); live jsonb; d jsonb; safe jsonb:='{}'; begin
 if a.kind='encounter' and r<>'gm' then return (j-'payload')||jsonb_build_object('payload',jsonb_build_object('title',a.payload->>'title','text',a.payload->>'text')); end if;
 if a.kind not in ('pc','npc') then return j; end if;
 live:=public.mp_campaign432_source(a.kind,a.author,a.payload->>'source');
 if live is null then return null; end if;
 if r='gm' or (a.kind='pc' and a.author=u) then
   return j||jsonb_build_object('payload',jsonb_build_object('source',a.payload->>'source','sheet',live,'source_version',md5(live::text)));
 end if;
 if a.visible then return (j-'payload')||jsonb_build_object('payload',jsonb_build_object('sheet',live)); end if;
 if a.kind<>'pc' or cardinality(a.shared_fields)=0 then return null; end if;
 d:=live->'data';
 if 'name'=any(a.shared_fields) then safe:=safe||jsonb_build_object('Name',d->>'name'); end if;
 if 'level'=any(a.shared_fields) then safe:=safe||jsonb_build_object('Level',jsonb_array_length(coalesce(d->'levels','[]'))); end if;
 if 'ranks'=any(a.shared_fields) then safe:=safe||jsonb_build_object('Ability ranks',d->'ranks'); end if;
 if 'notes'=any(a.shared_fields) then safe:=safe||jsonb_build_object('Notes',d->>'notes'); end if;
 return (j-'payload')||jsonb_build_object('payload',jsonb_build_object('summary',safe));
end $$;
revoke all on function public.mp_campaign432_view(public.mp_shared_entries,uuid,text) from public,anon,authenticated;
-- Non-sensitive notification counters; actual data still comes only from the permission-filtered RPC.
create table if not exists public.mp_shared_signal432(campaign uuid primary key references public.mp_shared_campaigns(id) on delete cascade, revision bigint not null default 0);
alter table public.mp_shared_signal432 enable row level security;
revoke all on public.mp_shared_signal432 from public,anon,authenticated;
grant select on public.mp_shared_signal432 to authenticated;
create or replace function public.mp_campaign432_member(cid uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select exists(select 1 from public.mp_shared_members where campaign=cid and account=auth.uid()) $$;
revoke all on function public.mp_campaign432_member(uuid) from public,anon;
grant execute on function public.mp_campaign432_member(uuid) to authenticated;
drop policy if exists mp_signal_member432 on public.mp_shared_signal432;
create policy mp_signal_member432 on public.mp_shared_signal432 for select to authenticated using(public.mp_campaign432_member(campaign));
create or replace function public.mp_campaign432_signal() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare cid uuid; who uuid; sid text; k text; begin
 if TG_TABLE_NAME in ('mp_characters','mp_npcs') then
   if TG_OP='DELETE' then who:=old.owner; sid:=old.id::text; else who:=new.owner; sid:=new.id::text; end if;
   k:=case when TG_TABLE_NAME='mp_characters' then 'pc' else 'npc' end;
   for cid in select distinct campaign from public.mp_shared_entries where author=who and kind=k and payload->>'source'=sid order by campaign loop
     insert into public.mp_shared_signal432 values(cid,1) on conflict(campaign) do update set revision=mp_shared_signal432.revision+1;
   end loop;
 else
   if TG_TABLE_NAME='mp_shared_campaigns' then cid:=new.id; elsif TG_OP='DELETE' then cid:=old.campaign; else cid:=new.campaign; end if;
   if exists(select 1 from public.mp_shared_campaigns where id=cid) then insert into public.mp_shared_signal432 values(cid,1) on conflict(campaign) do update set revision=mp_shared_signal432.revision+1; end if;
 end if;
 return null;
end $$;
revoke all on function public.mp_campaign432_signal() from public,anon,authenticated;
drop trigger if exists mp_signal432 on public.mp_shared_entries;
create trigger mp_signal432 after insert or update or delete on public.mp_shared_entries for each row execute function public.mp_campaign432_signal();
drop trigger if exists mp_signal432 on public.mp_shared_members;
create trigger mp_signal432 after insert or update or delete on public.mp_shared_members for each row execute function public.mp_campaign432_signal();
drop trigger if exists mp_signal432 on public.mp_shared_campaigns;
create trigger mp_signal432 after insert or update on public.mp_shared_campaigns for each row execute function public.mp_campaign432_signal();
drop trigger if exists mp_signal432 on public.mp_characters;
create trigger mp_signal432 after insert or update or delete on public.mp_characters for each row execute function public.mp_campaign432_signal();
drop trigger if exists mp_signal432 on public.mp_npcs;
create trigger mp_signal432 after insert or update or delete on public.mp_npcs for each row execute function public.mp_campaign432_signal();
do $$ begin if exists(select 1 from pg_publication where pubname='supabase_realtime') and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mp_shared_signal432') then alter publication supabase_realtime add table public.mp_shared_signal432; end if; end $$;
-- creator is the current campaign owner, not immutable creation history.
-- Normalize legacy co-GM memberships to the single current owner.
insert into public.mp_shared_members(campaign,account,role)
select id,creator,'gm' from public.mp_shared_campaigns
on conflict(campaign,account) do update set role='gm';
update public.mp_shared_members m set role='player' from public.mp_shared_campaigns c
where m.campaign=c.id and m.account<>c.creator and m.role='gm';
create unique index if not exists mp_shared_one_gm433 on public.mp_shared_members(campaign) where role='gm';
-- Standalone encounter plans. Existing installations keep their table and policies.
create table if not exists public.mp_planning_records(owner uuid not null references auth.users on delete cascade,id text not null,kind text not null,payload jsonb not null,updated_at timestamptz not null default now(),primary key(owner,id));
alter table public.mp_planning_records enable row level security;
grant select,insert,update,delete on public.mp_planning_records to authenticated;
drop policy if exists mp_plan_owner434 on public.mp_planning_records;
create policy mp_plan_owner434 on public.mp_planning_records for all to authenticated using(owner=auth.uid()) with check(owner=auth.uid());
create or replace function public.mp_plan_save434(p_id text,p_old jsonb,p_new jsonb) returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); prior jsonb; begin
 if u is null then raise exception 'Sign in first'; end if;
 if p_new->>'kind' is distinct from 'encounter' or p_new->>'id' is distinct from p_id or octet_length(p_new::text)>2000000 then raise exception 'Invalid encounter or encounter too large'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text||':'||p_id,0));
 select payload||jsonb_build_object('id',id::text,'kind',kind) into prior from public.mp_planning_records where owner=u and id::text=p_id and kind='encounter' for update;
 if prior is distinct from p_old then raise exception 'Encounter changed on another device. Your edit was not applied; reopen the latest version.'; end if;
 if prior is null then insert into public.mp_planning_records(owner,id,kind,payload) select r.owner,r.id,r.kind,r.payload from jsonb_populate_record(null::public.mp_planning_records,jsonb_build_object('owner',u,'id',p_id,'kind','encounter','payload',p_new)) r;
 else update public.mp_planning_records set payload=p_new,updated_at=now() where owner=u and id::text=p_id and kind='encounter'; end if;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.mp_plan_save434(text,jsonb,jsonb) from public,anon;
grant execute on function public.mp_plan_save434(text,jsonb,jsonb) to authenticated;
do $$ begin if exists(select 1 from pg_publication where pubname='supabase_realtime') then
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mp_planning_records') then alter publication supabase_realtime add table public.mp_planning_records; end if;
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mp_characters') then alter publication supabase_realtime add table public.mp_characters; end if;
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='mp_npcs') then alter publication supabase_realtime add table public.mp_npcs; end if;
 end if; end $$;
-- All access goes through one authenticated RPC. Never return a private entry to a player.
create or replace function public.mp_campaign433(p_action text, p_campaign uuid default null, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); c public.mp_shared_campaigns%rowtype; r text; k text; e public.mp_shared_entries%rowtype; target uuid; par uuid; src jsonb; d jsonb; v boolean; rev int; out jsonb; member_id uuid; source_id text;
begin
 if u is null then raise exception 'Sign in first'; end if;
 if p_action='list' then
   return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'name',a.name,'role',m.role) order by a.name) from public.mp_shared_members m join public.mp_shared_campaigns a on a.id=m.campaign where m.account=u),'[]'::jsonb);
 elsif p_action='create' then
   insert into public.mp_shared_campaigns(name,creator) values(trim(p_args->>'name'),u) returning * into c;
   insert into public.mp_shared_members values(c.id,u,'gm'); return jsonb_build_object('id',c.id);
 elsif p_action='join' then
   select * into c from public.mp_shared_campaigns where invite=(p_args->>'code')::uuid for update;
   if not found then raise exception 'Invalid invitation'; end if;
   insert into public.mp_shared_members values(c.id,u,'player') on conflict do nothing; return jsonb_build_object('id',c.id);
 end if;
 -- Lock campaign to serialize membership changes with writes.
 select * into c from public.mp_shared_campaigns where id=p_campaign for update;
 select role into r from public.mp_shared_members where campaign=p_campaign and account=u;
 if r is null then raise exception 'Campaign access denied'; end if;
 if p_action='read' then
   return jsonb_build_object('id',c.id,'name',c.name,'role',r,'creator',c.creator,'invite',case when r='gm' then c.invite else null end,
    'members',coalesce((select jsonb_agg(jsonb_build_object('id',m.account,'role',m.role,'name',coalesce(p.username,'Member'))) from public.mp_shared_members m left join public.mp_profiles p on p.id=m.account where m.campaign=c.id),'[]'::jsonb),
    'entries',coalesce((select jsonb_agg(v.j order by a.updated_at) from public.mp_shared_entries a cross join lateral (select public.mp_campaign432_view(a,u,r) as j) v where a.campaign=c.id and v.j is not null and (r='gm' or a.kind in ('pc','session','group_note','reveal') or (a.kind in ('npc','encounter','roll') and a.visible) or (a.kind='roll' and a.author=u))),'[]'::jsonb));
 elsif p_action='library' then
   return coalesce((select jsonb_agg(q.j order by q.j->>'name',q.j->>'id') from (
      select jsonb_build_object('id',a.id::text,'kind','pc','name',coalesce(a.payload->'data'->>'name','Unnamed PC'),'level',jsonb_array_length(a.payload->'data'->'levels')) as j
      from public.mp_characters a where a.owner=u and a.payload->>'step'='4' and jsonb_typeof(a.payload->'data'->'levels')='array'
      union all
      select jsonb_build_object('id',a.id::text,'kind','npc','name',coalesce(a.payload->>'name','Unnamed NPC'),'level',coalesce(a.payload->'target','0'::jsonb)) as j
      from public.mp_npcs a where r='gm' and a.owner=u and a.payload->>'finished'='true'
   ) q),'[]'::jsonb);
 elsif p_action='import_encounter434' then
   if r<>'gm' then raise exception 'GM only'; end if;
   source_id:=p_args->>'source';
   select payload into src from public.mp_planning_records where owner=u and id::text=source_id and kind='encounter';
   if src is null then raise exception 'Saved encounter not found in your account'; end if;
   d:=p_args->'plan';
   if jsonb_typeof(d) is distinct from 'object' or d->>'id' is distinct from source_id or jsonb_typeof(d->'combatants') is distinct from 'array' or jsonb_array_length(d->'combatants')>100 or octet_length(d::text)>1800000 then raise exception 'Invalid or oversized encounter'; end if;
   insert into public.mp_shared_entries(campaign,kind,author,payload,visible) values(c.id,'encounter',u,jsonb_build_object('title',src->>'name','text',coalesce(src->>'notes',''),'plan',d,'source',source_id),false) returning id into target;
   return jsonb_build_object('id',target);
 elsif p_action='rotate' then
   if r<>'gm' then raise exception 'GM only'; end if; update public.mp_shared_campaigns set invite=gen_random_uuid() where id=c.id;
 elsif p_action='transfer' then
   if r<>'gm' or u<>c.creator then raise exception 'Only the current Game Master may transfer authority'; end if;
   member_id:=(p_args->>'id')::uuid;
   if member_id is null or member_id=u or not exists(select 1 from public.mp_shared_members where campaign=c.id and account=member_id and role='player') then raise exception 'Choose a joined Player'; end if;
   -- The campaign row lock above serializes all membership actions. The change is atomic.
   update public.mp_shared_members set role='player' where campaign=c.id and account=u;
   update public.mp_shared_members set role='gm' where campaign=c.id and account=member_id;
   update public.mp_shared_campaigns set creator=member_id,invite=gen_random_uuid() where id=c.id;
   if coalesce((p_args->>'leave')::boolean,false) then
     delete from public.mp_shared_entries where campaign=c.id and author=u and kind in ('pc','npc');
     delete from public.mp_shared_members where campaign=c.id and account=u;
   end if;
 elsif p_action='leave' then
   if r='gm' or u=c.creator then raise exception 'Transfer Game Master authority to a joined Player before leaving'; end if;
   delete from public.mp_shared_entries where campaign=c.id and author=u and kind in ('pc','npc');
   delete from public.mp_shared_members where campaign=c.id and account=u;
 elsif p_action='delete_campaign' then
   if r<>'gm' or u<>c.creator then raise exception 'GM only'; end if;
   delete from public.mp_shared_campaigns where id=c.id;
 elsif p_action='member' then
   if r<>'gm' or u<>c.creator then raise exception 'GM only'; end if;
   member_id:=(p_args->>'id')::uuid;
   if member_id is null or member_id=c.creator then raise exception 'Cannot remove the current Game Master; transfer authority first'; end if;
   if p_args->>'role' is distinct from 'remove' then raise exception 'Use transfer to change the Game Master'; end if;
   delete from public.mp_shared_entries where campaign=c.id and author=member_id and kind in ('pc','npc');
   delete from public.mp_shared_members where campaign=c.id and account=member_id;
 elsif p_action='rename' then
   if r<>'gm' then raise exception 'GM only'; end if; update public.mp_shared_campaigns set name=trim(p_args->>'name') where id=c.id;
 elsif p_action='publish' then
   k:=p_args->>'kind'; source_id:=p_args->>'source';
   if k='pc' then select payload into src from public.mp_characters where owner=u and id::text=source_id; if src is null or src->>'step' is distinct from '4' or jsonb_typeof(src->'data'->'levels') is distinct from 'array' then raise exception 'Finished cloud PC required'; end if;
   elsif k='npc' and r='gm' then select payload into src from public.mp_npcs where owner=u and id::text=source_id; if src is null or src->>'finished' is distinct from 'true' then raise exception 'Finished cloud NPC required'; end if;
   else raise exception 'Not permitted'; end if;
   if exists(select 1 from public.mp_shared_entries where campaign=c.id and author=u and kind=k and payload->>'source'=source_id) then raise exception 'Already published'; end if;
   insert into public.mp_shared_entries(campaign,kind,author,payload) values(c.id,k,u,jsonb_build_object('source',source_id,'sheet',src));
 elsif p_action='add' then
   k:=p_args->>'kind'; d:=p_args->'payload'; par:=nullif(p_args->>'parent','')::uuid;
   if k not in ('session','group_note','gm_note','reveal','encounter','roll') or k is null then raise exception 'Invalid kind'; end if;
   if r<>'gm' and k not in ('group_note','roll') then raise exception 'GM only'; end if;
   if k in ('group_note','gm_note') and not exists(select 1 from public.mp_shared_entries where id=par and campaign=c.id and kind='session') then raise exception 'Session not found'; end if;
   if k='roll' then if jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>20000 then raise exception 'Invalid roll'; end if; insert into public.mp_shared_entries(campaign,kind,author,payload,visible) values(c.id,k,u,d,r<>'gm' or coalesce((p_args->>'visible')::boolean,false)); return jsonb_build_object('ok',true); end if;
   if jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>100000 then raise exception 'Invalid content'; end if;
   insert into public.mp_shared_entries(campaign,kind,author,parent,payload,visible) values(c.id,k,u,par,d,k in ('group_note','session','reveal'));
 elsif p_action in ('update','delete','visibility') then
   target:=(p_args->>'id')::uuid; select * into e from public.mp_shared_entries where id=target and campaign=c.id for update;
   if not found then raise exception 'Entry not found'; end if;
   if r<>'gm' and not (e.kind='group_note' or (e.kind='pc' and e.author=u)) then raise exception 'Editing not permitted'; end if;
   if p_action='visibility' then
     if e.kind not in ('pc','npc','encounter') or (r<>'gm' and not (e.kind='pc' and e.author=u)) then raise exception 'Visibility not permitted'; end if;
     update public.mp_shared_entries set visible=coalesce((p_args->>'visible')::boolean,false),shared_fields=case when e.kind='pc' then array(select distinct x from jsonb_array_elements_text(coalesce(p_args->'fields','[]')) x where x in ('name','level','ranks','notes')) else '{}'::text[] end,revision=revision+1,updated_at=now() where id=e.id;
   else
     rev:=(p_args->>'revision')::int; if rev is distinct from e.revision then raise exception 'Someone changed this entry. Reload and merge your changes.'; end if;
     if p_action='delete' then
       if r<>'gm' and e.kind='group_note' and e.author<>u then raise exception 'Only author or GM may delete notes'; end if;
       delete from public.mp_shared_entries where campaign=c.id and (id=e.id or (e.kind='session' and parent=e.id));
     else
       d:=p_args->'payload'; if jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>2000000 then raise exception 'Invalid content'; end if;
       if e.kind in ('pc','npc') then
         if jsonb_typeof(d->'sheet') is distinct from 'object' then raise exception 'Invalid sheet'; end if;
         source_id:=e.payload->>'source';
         if e.kind='pc' then
           select payload into src from public.mp_characters where owner=e.author and id::text=source_id for update;
         else select payload into src from public.mp_npcs where owner=e.author and id::text=source_id for update; end if;
         if src is null or md5(src::text) is distinct from p_args->>'source_version' then raise exception 'The original sheet changed. Reload before saving.'; end if;
         if e.kind='pc' then
           if d->'sheet'->>'step' is distinct from '4' or jsonb_typeof(d->'sheet'->'data'->'levels') is distinct from 'array' then raise exception 'Finished PC required'; end if;
           d:=jsonb_set(d->'sheet','{id}',src->'id');
           update public.mp_characters set payload=d,updated_at=now() where owner=e.author and id::text=source_id;
         else
           if d->'sheet'->>'finished' is distinct from 'true' then raise exception 'Finished NPC required'; end if;
           d:=jsonb_set(d->'sheet','{id}',src->'id');
           update public.mp_npcs set payload=d where owner=e.author and id::text=source_id;
         end if;
         d:=jsonb_build_object('source',e.payload->'source','sheet',d);
       end if;
       update public.mp_shared_entries set payload=d,revision=revision+1,updated_at=now() where id=e.id;
       if e.kind in ('pc','npc') then return jsonb_build_object('ok',true,'revision',e.revision+1,'source_version',md5((d->'sheet')::text)); end if;
       return jsonb_build_object('ok',true,'revision',e.revision+1);
     end if;
   end if;
 else raise exception 'Unknown action'; end if;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.mp_campaign433(text,uuid,jsonb) from public,anon;
grant usage on schema public to authenticated;
grant execute on function public.mp_campaign433(text,uuid,jsonb) to authenticated;
do $$ begin if to_regprocedure('public.mp_campaign431(text,uuid,jsonb)') is not null then execute 'revoke all on function public.mp_campaign431(text,uuid,jsonb) from public,anon,authenticated'; end if; end $$;
do $$ begin if to_regprocedure('public.mp_campaign432(text,uuid,jsonb)') is not null then execute 'revoke all on function public.mp_campaign432(text,uuid,jsonb) from public,anon,authenticated'; end if; end $$;
notify pgrst, 'reload schema';
commit;
