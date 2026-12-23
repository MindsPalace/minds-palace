-- Mind's Palace v0.4.55: restricted combat requests, revealed target names only.
begin;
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
