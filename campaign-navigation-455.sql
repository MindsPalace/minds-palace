-- Mind's Palace v0.4.55: incremental campaign navigation, encounter recovery, strict revealed target eligibility.
-- Run once in Supabase SQL Editor AFTER the existing account and campaign schemas. Safe to rerun.
begin;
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
create table if not exists public.mp_combat454_targets (
 id uuid primary key default gen_random_uuid(),
 campaign uuid not null references public.mp_shared_campaigns(id) on delete cascade,
 entry uuid not null references public.mp_shared_entries(id) on delete cascade,
 copy_id text not null default '', enabled boolean not null default false,
 unique(entry,copy_id)
);
create table if not exists public.mp_combat454_effects (
 id uuid primary key, campaign uuid not null references public.mp_shared_campaigns(id) on delete cascade,
 sender uuid not null references auth.users(id) on delete cascade,
 source_entry uuid not null references public.mp_shared_entries(id) on delete cascade,
 target uuid not null references public.mp_combat454_targets(id) on delete cascade,
 kind text not null check(kind in ('damage','healing')),
 amount integer not null check(amount between 1 and 100000),
 damage_type text not null default '' check(damage_type in ('','Fire','Frost','Force','Lightning','Wave','Piercing','Bludgeoning','Slashing','Decay','Magic','Psychic','Spirit')), save_dc integer check(save_dc between 0 and 1000),
 attack_total integer, "natural" integer check("natural" between 1 and 20),
 outcome text not null default 'auto' check(outcome in ('auto','hit','miss')),
 state text not null default 'pending' check(state in ('pending','applied','declined')),
 positive boolean not null default false, created_at timestamptz not null default now()
);
create index if not exists mp_combat454_inbox on public.mp_combat454_effects(campaign,state);
alter table public.mp_combat454_targets enable row level security;
alter table public.mp_combat454_effects enable row level security;
revoke all on public.mp_combat454_targets,public.mp_combat454_effects from public,anon,authenticated;
-- Internal helper. Never grant execute to browser roles.
create or replace function public.mp_combat454_sheet(t public.mp_combat454_targets) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare e public.mp_shared_entries%rowtype; j jsonb;
begin
 select * into e from public.mp_shared_entries where id=t.entry and campaign=t.campaign;
 if not found then return null; end if;
 if e.kind in ('pc','npc') and t.copy_id='' then
   return public.mp_campaign432_source(e.kind,e.author,e.payload->>'source');
 elsif e.kind='encounter' and t.copy_id<>'' then
   select x->'sheet' into j from jsonb_array_elements(case when jsonb_typeof(e.payload->'plan'->'combatants')='array' then e.payload->'plan'->'combatants' else '[]'::jsonb end) x where x->>'id'=t.copy_id limit 1;
   return j;
 end if;
 return null;
end $$;
revoke all on function public.mp_combat454_sheet(public.mp_combat454_targets) from public,anon,authenticated;
create or replace function public.mp_combat454_visible(t public.mp_combat454_targets,e public.mp_shared_entries,u uuid,r text) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(((e).kind='pc' and ((e).visible or 'name'=any((e).shared_fields))) or ((e).kind='npc' and ((e).visible or (t).enabled)) or ((e).kind='encounter' and (t).enabled),false)
$$;
revoke all on function public.mp_combat454_visible(public.mp_combat454_targets,public.mp_shared_entries,uuid,text) from public,anon,authenticated;
create or replace function public.mp_combat454(p_action text,p_campaign uuid,p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare u uuid:=auth.uid(); r text; e public.mp_shared_entries%rowtype; t public.mp_combat454_targets%rowtype; q public.mp_combat454_effects%rowtype;
 src jsonb; patch jsonb; new_sheet jsonb; k text; nm text; amount integer; n integer; ix integer; id0 uuid; req jsonb; result jsonb:='[]'::jsonb; source_id text; final_amount integer; terminal text;
begin
 if u is null then raise exception 'Sign in first'; end if;
 -- Use the same campaign lock as the existing membership and sheet RPC.
 perform 1 from public.mp_shared_campaigns where id=p_campaign for update;
 select role into r from public.mp_shared_members where campaign=p_campaign and account=u;
 if r is null then raise exception 'Campaign access denied'; end if;
 if p_action in ('list','roster') then
   if p_action='roster' and r<>'gm' then raise exception 'GM only'; end if;
   insert into public.mp_combat454_targets(campaign,entry,copy_id)
   select p_campaign,a.id,'' from public.mp_shared_entries a where a.campaign=p_campaign and a.kind in ('pc','npc') on conflict(entry,copy_id) do nothing;
   insert into public.mp_combat454_targets(campaign,entry,copy_id)
   select distinct p_campaign,a.id,x->>'id' from public.mp_shared_entries a cross join lateral jsonb_array_elements(case when jsonb_typeof(a.payload->'plan'->'combatants')='array' then a.payload->'plan'->'combatants' else '[]'::jsonb end) x
   where a.campaign=p_campaign and a.kind='encounter' and coalesce(x->>'id','')<>'' and jsonb_typeof(x->'sheet')='object' on conflict(entry,copy_id) do nothing;
   for t in select * from public.mp_combat454_targets z where z.campaign=p_campaign loop
     select * into e from public.mp_shared_entries where id=t.entry;
     if p_action='list' and not public.mp_combat454_visible(t,e,u,r) then continue; end if;
     src:=public.mp_combat454_sheet(t); if src is null then continue; end if;
     nm:=coalesce(case when e.kind='pc' then src->'data'->>'name' else src->>'name' end,'Unnamed character');
     -- Only name and opaque target ID for players; no source identifiers, AC, health, sheet or defensive abilities.
     result:=result||jsonb_build_array(jsonb_build_object('id',t.id,'name',nm)||case when r='gm' then jsonb_build_object('kind',e.kind,'enabled',t.enabled,'targetable',public.mp_combat454_visible(t,e,u,r),'entry',t.entry,'copy',t.copy_id) else '{}'::jsonb end);
   end loop;
   return result;
 elsif p_action='visibility' then
   if r<>'gm' then raise exception 'GM only'; end if;
   update public.mp_combat454_targets z set enabled=coalesce((p_args->>'enabled')::boolean,false) from public.mp_shared_entries a where z.id=(p_args->>'id')::uuid and z.campaign=p_campaign and a.id=z.entry and a.kind in ('npc','encounter');
   if not found then raise exception 'NPC target not found'; end if;
   return jsonb_build_object('ok',true);
 elsif p_action='submit' then
   select * into e from public.mp_shared_entries where id=(p_args->>'source')::uuid and campaign=p_campaign;
   if not found or not (e.kind='pc' and (e.author=u or r='gm') or r='gm' and e.kind in ('npc','encounter')) then raise exception 'Source not permitted'; end if;
   if jsonb_typeof(p_args->'targets') is distinct from 'array' then raise exception 'Targets must be an array'; end if;
   if jsonb_array_length(p_args->'targets') not between 1 and 100 then raise exception 'Choose 1 to 100 targets'; end if;
   if (select count(distinct x->>'target') from jsonb_array_elements(p_args->'targets') x)<>jsonb_array_length(p_args->'targets') then raise exception 'Each target may appear only once per shared effect'; end if;
   k:=p_args->>'kind'; amount:=(p_args->>'amount')::integer;
   if k is null or k not in ('damage','healing') or amount is null or amount not between 1 and 100000 then raise exception 'Invalid effect'; end if;
   if e.kind in ('pc','npc') and public.mp_campaign432_source(e.kind,e.author,e.payload->>'source') is null then raise exception 'Source sheet unavailable'; end if;
   if e.kind='encounter' and not exists(select 1 from jsonb_array_elements(case when jsonb_typeof(e.payload->'plan'->'combatants')='array' then e.payload->'plan'->'combatants' else '[]'::jsonb end) x where x->>'id'=p_args->>'source_copy' and jsonb_typeof(x->'sheet')='object') then raise exception 'Select an active NPC battle copy'; end if;
   source_id:=e.id::text;
   for req in select value from jsonb_array_elements(p_args->'targets') loop
     id0:=(req->>'id')::uuid;
     select * into t from public.mp_combat454_targets where id=(req->>'target')::uuid and campaign=p_campaign;
     if not found then raise exception 'Target unavailable'; end if;
     select * into e from public.mp_shared_entries where id=t.entry;
     if not public.mp_combat454_visible(t,e,u,r) or public.mp_combat454_sheet(t) is null then raise exception 'Target unavailable'; end if;
     insert into public.mp_combat454_effects(id,campaign,sender,source_entry,target,kind,amount,damage_type,save_dc,attack_total,"natural",outcome)
     values(id0,p_campaign,u,source_id::uuid,t.id,k,amount,coalesce(p_args->>'damage_type',''),(p_args->>'save_dc')::integer,(req->>'attack_total')::integer,(req->>'natural')::integer,coalesce(req->>'outcome','auto')) on conflict(id) do nothing;
     select * into q from public.mp_combat454_effects where id=id0;
     if q.sender<>u or q.campaign<>p_campaign or q.target<>t.id or q.source_entry<>source_id::uuid or q.kind<>k or q.amount<>amount or q.damage_type<>coalesce(p_args->>'damage_type','') or q.save_dc is distinct from (p_args->>'save_dc')::integer or q.attack_total is distinct from (req->>'attack_total')::integer or q."natural" is distinct from (req->>'natural')::integer or q.outcome is distinct from coalesce(req->>'outcome','auto') then raise exception 'Request ID already used'; end if;
     result:=result||jsonb_build_array(jsonb_build_object('id',q.id,'state',q.state,'positive',q.positive));
   end loop;
   return result;
 elsif p_action='status' then
   -- The attacker receives only outcome and whether positive damage occurred, never defender details.
   return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'state',a.state,'positive',a.positive)) from public.mp_combat454_effects a where a.campaign=p_campaign and a.sender=u and a.id::text in (select jsonb_array_elements_text(coalesce(p_args->'ids','[]')))),'[]'::jsonb);
 elsif p_action='inbox' then
   for q in select a.* from public.mp_combat454_effects a join public.mp_combat454_targets z on z.id=a.target join public.mp_shared_entries b on b.id=z.entry where a.campaign=p_campaign and a.state='pending' and (r='gm' or b.kind='pc' and b.author=u) order by a.created_at limit 100 loop
     select * into t from public.mp_combat454_targets where id=q.target;
     select * into e from public.mp_shared_entries where id=t.entry;
     src:=public.mp_combat454_sheet(t); if src is null then continue; end if;
     nm:=coalesce(case when e.kind='pc' then src->'data'->>'name' else src->>'name' end,'Unnamed character');
     result:=result||jsonb_build_array(jsonb_build_object('id',q.id,'name',nm,'kind',q.kind,'amount',q.amount));
   end loop;
   return result;
 elsif p_action in ('review','resolve') then
   select * into q from public.mp_combat454_effects where id=(p_args->>'id')::uuid and campaign=p_campaign for update;
   if not found then raise exception 'Effect unavailable'; end if;
   select * into t from public.mp_combat454_targets where id=q.target;
   select * into e from public.mp_shared_entries where id=t.entry and campaign=p_campaign for update;
   if not found or not (r='gm' or e.kind='pc' and e.author=u) then raise exception 'Only the defender or GM may resolve this effect'; end if;
   if q.state<>'pending' then return jsonb_build_object('state',q.state,'positive',q.positive,'changed',false); end if;
   if e.kind='pc' then select payload into src from public.mp_characters where owner=e.author and id=e.payload->>'source' for update;
   elsif e.kind='npc' then select payload into src from public.mp_npcs where owner=e.author and id=e.payload->>'source' for update;
   elsif e.kind='encounter' then
     select x.v->'sheet',(x.i-1)::integer into src,ix from jsonb_array_elements(case when jsonb_typeof(e.payload->'plan'->'combatants')='array' then e.payload->'plan'->'combatants' else '[]'::jsonb end) with ordinality x(v,i) where x.v->>'id'=t.copy_id limit 1;
   end if;
   if src is null then raise exception 'Target sheet unavailable'; end if;
   if p_action='review' then return jsonb_build_object('id',q.id,'state','pending','kind',q.kind,'amount',q.amount,'damage_type',q.damage_type,'save_dc',q.save_dc,'attack_total',q.attack_total,'natural',q."natural",'outcome',q.outcome,'sheet',src,'entry',e.id,'entry_revision',e.revision,'copy',t.copy_id,'sheet_kind',case when e.kind='pc' then 'pc' else 'npc' end,'version',md5(src::text)); end if;
   -- The defender can reject a miss or fully prevented effect without editing any sheet fields.
   if p_args->>'version' is distinct from md5(src::text) then raise exception 'Target changed. Reopen the incoming effect'; end if;
   final_amount:=(p_args->>'final_amount')::integer;
   if final_amount is null or final_amount not between 0 and 100000 then raise exception 'Invalid resolved amount'; end if;
   if q.kind='damage' and final_amount>0 and not public.mp_combat454_visible(t,e,u,r) then raise exception 'Target is no longer revealed; resolve as zero or reveal the target again'; end if;
   if final_amount=0 then
     update public.mp_combat454_effects set state='declined',positive=false where id=q.id;
     return jsonb_build_object('state','declined','positive',false,'changed',false);
   end if;
   patch:=p_args->'fields';
   if jsonb_typeof(patch) is distinct from 'object' then raise exception 'Health fields required'; end if;
   -- Only explicit health/exhaustion fields, never abilities, resources, notes, identity or visibility.
   if e.kind='pc' then
     if not (patch ?& array['damage','bonusHealth','exhaustion','exhaustionDamage','criticalMax452']) or exists(select 1 from jsonb_object_keys(patch) x where x not in ('damage','bonusHealth','exhaustion','exhaustionDamage','criticalMax452')) then raise exception 'Invalid PC health fields'; end if;
   else
     if not (patch ?& array['hp','bonusHealth','exhaustion','criticalDamage']) or exists(select 1 from jsonb_object_keys(patch) x where x not in ('hp','bonusHealth','exhaustion','criticalDamage')) then raise exception 'Invalid NPC health fields'; end if;
   end if;
   if exists(select 1 from jsonb_each(patch) x where jsonb_typeof(x.value)<>'number' or x.value::text !~ '^-?[0-9]+$' or (x.value::text)::numeric not between -100000000 and 100000000 or (x.key<>'hp' and (x.value::text)::numeric<0)) then raise exception 'Invalid health values'; end if;
   if e.kind='pc' then
     new_sheet:=jsonb_set(src,'{data}',(src->'data')||patch);
     update public.mp_characters set payload=new_sheet,updated_at=now() where owner=e.author and id=e.payload->>'source';
     update public.mp_shared_entries set payload=jsonb_set(payload,'{sheet}',new_sheet),revision=revision+1,updated_at=now() where id=e.id;
   elsif e.kind='npc' then
     new_sheet:=src||patch;
     update public.mp_npcs set payload=new_sheet where owner=e.author and id=e.payload->>'source';
     update public.mp_shared_entries set payload=jsonb_set(payload,'{sheet}',new_sheet),revision=revision+1,updated_at=now() where id=e.id;
   else
     new_sheet:=src||patch;
     update public.mp_shared_entries set payload=jsonb_set(payload,array['plan','combatants',ix::text,'sheet'],new_sheet,false),revision=revision+1,updated_at=now() where id=e.id;
   end if;
   update public.mp_combat454_effects set state='applied',positive=true where id=q.id;
   return jsonb_build_object('state','applied','positive',true,'changed',true,'revision',e.revision+1,'source_version',md5(new_sheet::text));
 end if;
 raise exception 'Unknown combat action';
end $$;
revoke all on function public.mp_combat454(text,uuid,jsonb) from public,anon;
grant execute on function public.mp_combat454(text,uuid,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
