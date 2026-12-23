
window.MPInput447=(()=>{const pending=new WeakMap();function cancel(el){const p=el&&pending.get(el);if(p){cancelAnimationFrame(p.frame);clearTimeout(p.timer);pending.delete(el);}}function schedule(el,fn){if(!el)return;cancel(el);const p={};pending.set(el,p);p.frame=requestAnimationFrame(()=>{p.timer=setTimeout(()=>{if(pending.get(el)!==p)return;pending.delete(el);if(el.isConnected)fn();},0);});}return {schedule,cancel};})();

;
window.MPPerf446={same:(a,b)=>{const canon=v=>JSON.stringify(v,(_k,x)=>x&&typeof x==='object'&&!Array.isArray(x)?Object.fromEntries(Object.keys(x).sort().map(k=>[k,x[k]])):x);return canon(a)===canon(b);}};
;

/* Mind's Palace V0.4.17: server-authorized admin controls. */
(()=>{
'use strict';
const standard=()=>({admin:false,unlimited:false,suspended:false}), cache=new Map();
const client=()=>window.mpNpcClient;
async function rpc(name,args={}){const c=client();if(!c)throw Error('Connect your account first.');const r=await c.rpc(name,args);if(r.error)throw Error(r.error.message||String(r.error));return r.data;}
async function refresh(id){if(!id||!client())return standard();let role=standard();try{let user=await client().auth.getUser();if(user.error||user.data?.user?.id!==id){cache.delete(id);return role;}let r=await rpc('mp_admin_status');role={admin:r?.admin===true,unlimited:r?.unlimited===true,suspended:r?.suspended===true};}catch(e){/* Fail closed if the migration is missing or the network fails. */}cache.set(id,role);return role;}
function current(id){return cache.get(id)||standard();}
async function allSheets(table,owner){const result=[];let after=null;for(;;){let q=client().from(table).select('id,payload').eq('owner',owner).order('id',{ascending:true}).limit(100);if(after!==null)q=q.gt('id',after);let r=await q;if(r.error)throw r.error;let rows=r.data||[];if(!rows.length)break;result.push(...rows);let next=rows.at(-1).id;if(typeof next!=='string'||next===after)throw Error('Could not paginate saved sheets');after=next;}return result;}
const E=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let dialog, query='', offset=0, busy=false, epoch=0;
function ensureDialog(){if(dialog)return dialog;dialog=document.createElement('dialog');dialog.className='mp-account mp-admin-dialog';dialog.setAttribute('aria-label','Administrator dashboard');document.body.append(dialog);dialog.addEventListener('close',()=>{epoch++;});return dialog;}
async function open(){query='';offset=0;const d=ensureDialog();if(!d.open)d.showModal();await draw();}
async function draw(){const d=ensureDialog(), g=++epoch;d.innerHTML='<h2>Administrator dashboard</h2><p role="status">Loading…</p><button data-admin-close>Close</button>';d.querySelector('[data-admin-close]').onclick=()=>d.close();try{let [summary,rows]=await Promise.all([rpc('mp_admin_summary'),rpc('mp_admin_accounts',{p_name:query,p_offset:offset})]);if(g!==epoch||!d.open)return;d.innerHTML=`<h2>Administrator dashboard</h2><p>Manage public listings and account privileges. Private sheets are not accessible here.</p><div class="mp-admin-stats">${[['Registered accounts',summary.accounts],['Usernames registered',summary.profiles],['Published NPCs',summary.published],['Featured NPCs',summary.featured],['Publishing suspended',summary.suspended]].map(([a,b])=>`<div><strong>${E(b)}</strong><small>${a}</small></div>`).join('')}</div><button data-admin-library>Moderate public NPCs</button> <button data-admin-reports>Review NPC reports</button><h3>Account privileges</h3><form><label>Search username<input name="query" value="${E(query)}" maxlength="24"></label><button type="submit">Search</button></form><p role="status"></p><div class="mp-admin-accounts">${rows.length?rows.map(x=>`<article><strong>${E(x.username)}</strong><p>${x.admin?'Administrator':x.unlimited?'Unlimited storage':'Standard storage'} · ${x.suspended?'Publishing suspended':'Publishing enabled'}</p>${x.admin?'<small>Administrator roles are managed in Supabase.</small>':`<div class="mp-admin-actions"><button data-id="${E(x.id)}" data-policy="unlimited" data-value="${!x.unlimited}">${x.unlimited?'Restore 10 PC / 20 NPC caps':'Grant unlimited storage'}</button><button data-id="${E(x.id)}" data-policy="suspended" data-value="${!x.suspended}">${x.suspended?'Restore publishing':'Suspend publishing'}</button></div>`}</article>`).join(''):'<p>No matching accounts.</p>'}</div><div class="mp-admin-actions"><button data-prev ${offset===0?'disabled':''}>Previous</button><span>Page ${Math.floor(offset/25)+1}</span><button data-next ${rows.length<25?'disabled':''}>Next</button></div><button data-admin-close>Close</button>`;
 d.querySelector('[data-admin-close]').onclick=()=>d.close();d.querySelector('[data-admin-library]').onclick=()=>{d.close();location.hash='#premade';};d.querySelector('[data-admin-reports]').onclick=()=>{d.close();location.hash='#reports';};d.querySelector('form').onsubmit=e=>{e.preventDefault();query=e.target.elements.query.value.trim();offset=0;draw();};d.querySelector('[data-prev]').onclick=()=>{offset=Math.max(0,offset-25);draw();};d.querySelector('[data-next]').onclick=()=>{offset+=25;draw();};d.querySelectorAll('[data-policy]').forEach(b=>b.onclick=async()=>{if(busy)return;if(!confirm(b.textContent+' for '+b.closest('article').querySelector('strong').textContent+'? Existing saved sheets and published listings are not deleted.'))return;busy=true;b.disabled=true;try{await rpc('mp_admin_account_policy',{p_user:b.dataset.id,p_action:b.dataset.policy,p_value:b.dataset.value==='true'});await draw();}catch(e){d.querySelector('[role=status]').textContent=e.message;b.disabled=false;}finally{busy=false;}});
 }catch(e){if(g===epoch&&d.open)d.querySelector('[role=status]').textContent=e.message;}}
window.MPAdmin={refresh,current,allSheets,open,rpc,clear:()=>{cache.clear();epoch++;if(dialog?.open)dialog.close();}};
})();


;

/* Shared class proficiency rules, Mind's Palace rulebook pp. 75-294. */
window.MPTraining=(()=>{
const ranks=['Strength','Dexterity','Constitution','Intelligence','Wisdom','Charisma'], S='Strength',D='Dexterity',C='Constitution',I='Intelligence',W='Wisdom',H='Charisma';
const any=x=>[[x],ranks.filter(k=>k!==x)], fixed=(a,b)=>[[a],[b]], phys=x=>[[x],[S,D]], both=[[W,I],[S,D]];
const rules={Athlete:[2,fixed(S,D),'LM',''],Bard:[4,any(H),'L','LM'],Constructor:[3,any(I),'L','L'],Druid:[2,any(W),'','L'],Enchanter:[3,any(I),'LM','L'],Envoy:[3,phys(I),'LMHS','LMH'],Fighter:[2,fixed(S,D),'LMHS','LMH',['Ferocity','Quickness']],Follower:[2,any(W),'L','LM'],Monk:[2,phys(W),'L',''],Oathkeeper:[2,phys(H),'LMHS','LMH'],Outcast:[3,fixed(H,C),'LM','LM'],Ranger:[3,phys(W),'LMS','LM'],Rogue:[3,[ranks,ranks],'LM','LM'],Shooter:[2,both,'LM','LMH'],Striker:[2,both,'LMS','LMH'],Sorcerer:[2,any(H),'','L'],Warlock:[2,any(H),'L','LM'],Wizard:[3,any(I),'','L']};
const rule=c=>rules[c]||[0,[],'',''];
const tier={Light:'L',Medium:'M',Heavy:'H',Shields:'S'};
function gear(blocks,type,kind){let code=tier[type];if(!code)return false;return blocks.some(b=>{if(b.skip)return false;let c=b.c,s=b.sub,l=b.lv;if(rule(c)[kind==='armor'?2:3].includes(code))return true;if((c==='Follower'&&s==='War'&&l>=1)||(c==='Wizard'&&s==='Battle'&&l>=2))return true;if(kind==='armor')return c==='Bard'&&s==='Art Of War'&&l>=3&&'MH'.includes(code)||c==='Enchanter'&&s==='Armor'&&l>=3&&'HS'.includes(code);return c==='Athlete'&&s==='Weapon Expert'&&l>=6||c==='Bard'&&s==='Art Of War'&&l>=3&&code==='H'||c==='Rogue'&&s==='1000 Cuts'&&l>=3&&code==='H'||c==='Enchanter'&&s==='Weapon'&&l>=3&&'MH'.includes(code);});}
function events(c,sub,lv,all,weaponList,melee,ranged){let out=[];const add=(id,label,mode,pool=all,new410=false)=>out.push({id,label,mode,pool,new410});
if(c==='Rogue'&&[1,7,13].includes(lv)){for(let j=0;j<2;j++)add('rogueP'+j,'Mastership: additional proficiency '+(j+1),1);for(let j=0;j<2;j++)add('rogueM'+j,'Mastership: upgrade proficiency '+(j+1),3);}
if(c==='Bard'&&[3,7,11].includes(lv))add('bard','Sharpened Skill: choose mastery',2);
if(c==='Outcast'&&lv===10)for(let j=0;j<2;j++)add('out'+j,'Good At Something: choose mastery '+(j+1),3);
if(c==='Rogue'&&lv===3){if(sub==='Burglar')add('burg','Nimble Fingers: Sleight Of Hand mastery',2,['Sleight Of Hand']);if(sub==='Spy')add('spy','Many Faced: mastery',2,['Deception','Persuasion','Performance','Intimidation']);if(sub==='Trapper')add('trap','Sneaking Snare: Intelligence mastery',2,['Arcana','Knowledge','Investigation','Spiritualism','Technology']);if(sub==='Stalker'){add('stalkM','Glazed Over Gaze: mastery',2,['Perception','Insight']);add('stalkP','Glazed Over Gaze: proficiency',1,['Perception','Insight']);out.at(-1).fallback=all;}}
if(c==='Outcast'&&lv===2&&sub==='Nurse')add('nurse','Defibrillate: Medicine mastery',2,['Medicine']);
if(c==='Fighter'&&sub==='Mental'&&(lv===3||lv>3&&lv%2===1))for(let j=0;j<(lv===3?2:1);j++)add('mental'+j,'Studious Strikes: additional skill',lv>=10?2:1);
if(c==='Rogue'&&[11,15].includes(lv))add('outmaneuver','Outmaneuver: saving throw proficiency',4,ranks,true);
if(c==='Rogue'&&sub==='Dodge'&&lv===17)for(let j=0;j<2;j++)add('unhittable'+j,'Unhittable: saving throw '+(j+1),4,ranks,true);
if(c==='Outcast'&&lv===15)for(let j=0;j<2;j++)add('notordinary'+j,'Not Ordinary: saving throw '+(j+1),4,ranks,true);
if(c==='Monk'&&lv===15)for(let j=0;j<6;j++)add('resilience'+j,'True Resilience: '+ranks[j],4,[ranks[j]],true);
if(c==='Athlete'&&lv===1)for(let j=0;j<2;j++)add('athleteweapon'+j,'Athlete Weapons: choose weapon '+(j+1),5,weaponList,true);
if(c==='Monk'&&lv===1){add('monkmelee','Weapon Training: melee weapon',5,melee,true);add('monkranged','Weapon Training: ranged weapon',5,ranged,true);}
return out;}
function validSaves(c,picks){let a=[],gs=rule(c)[1];for(let [i,g] of gs.entries()){let k=g.length===1?g[0]:picks?.[i];if(g.includes(k)&&!a.includes(k))a.push(k);}return a;}
function resolve(ev,map,saves,weapons,pick){let dest=ev.mode===4?saves:ev.mode===5?weapons:map;let eligible=k=>ev.mode===3?map[k]===1:ev.mode===2?map[k]!==2:!dest[k];let pool=ev.pool,allowed=pool.filter(eligible);if(!allowed.length&&ev.fallback){pool=ev.fallback;allowed=pool.filter(eligible);}let forfeited=!allowed.length;let k=pool.length===1?pool[0]:pick,valid=allowed.includes(k);if(valid)dest[k]=ev.mode===2||ev.mode===3?2:Math.max(dest[k]||0,1);return {...ev,pool,allowed,k,valid:valid||forfeited,forfeited};}
function styleSlots(blocks,db){let a=[];for(let [i,b] of blocks.entries()){let c=b.c;if(!db[c]||b.skip)continue;let levels=c==='Fighter'?[1,...(b.sub==='Tactician'?[10]:[]),13]:c==='Ranger'?[2,14]:[2];for(let lv of levels)if(b.lv>=lv&&!b.skippedLevels?.includes(lv))a.push({id:'block'+i+'style'+lv,label:c+' level/DL '+lv,pool:Object.keys(db[c]),c,lv});}return a;}
function styleChoices(slots,picks){let seen=new Set();let rows=slots.map(r=>{let name=picks?.[r.id],chosen=r.pool.includes(name)&&!seen.has(name);if(chosen)seen.add(name);return {...r,name:chosen?name:'',chosen};});return rows.map(r=>{let allowed=r.pool.filter(k=>k===r.name||!seen.has(k)),forfeited=!r.chosen&&!allowed.length;return {...r,allowed,forfeited,valid:r.chosen||forfeited};});}
return {rules,rule,gear,events,validSaves,resolve,ranks,styleSlots,styleChoices};})();


;

window.MPSpecialized=(()=>{
const shapeLevels=[1,2,5,6,9,10,13,14,17,18],pacts=['Amounted Mount','Contract Ledger','Familiar Protection','Invested Vestment','Pact Trinket','Pact Weapon Warranty','Redacted Capital'];
const shapeLimit=(lv,sub)=>shapeLevels.filter(x=>x<=lv).length+(sub==='Birthright'?2*[1,7,13,19].filter(x=>x<=lv).length:0);
const adhesionLimit=lv=>Math.ceil(lv/2);
const freePact=sub=>({Ledger:'Contract Ledger',Weapon:'Pact Weapon Warranty',Vestment:'Invested Vestment'}[sub]||'');
function pactSlots(lv,sub){let a=[];if(lv>=1&&sub==='Capital')a.push({id:'capital1a',lv:1},{id:'capital1b',lv:1});if(lv>=3)a.push({id:'base',lv:3});if(sub==='Capital'){if(lv>=6)a.push({id:'capital6a',lv:6},{id:'capital6b',lv:6});if(lv>=11)a.push({id:'capital11',lv:11});if(lv>=15)a.push({id:'capital15',lv:15});}return a;}
const prerequisite=text=>String(text||'').split(/Effects?:/i)[0];
function eligible(text,{lv,total,adhesions=[],capitals=[]}){if(!text)return false;let p=prerequisite(text);if(/\bNone\b/i.test(p))return true;if(/Pact capital besides/i.test(p))return capitals.some(x=>x&&x!=='Redacted Capital');let m=p.match(/at least (?:level )?(\d+)(?: levels?)?/i);if(m&&(/in Warlock/i.test(p)?lv:total)<+m[1])return false;let req=p.match(/Must have (.+?) and/i);if(req&&!adhesions.includes(req[1])&&!capitals.includes(req[1]))return false;return !!m||!!req;}
const repeatable=text=>/can take (?:this|the) (?:Adhesion|ability) multiple times/i.test(text||'')||/can (?:be )?taken multiple times/i.test(text||'');
function validList(list,db,limit,allow=()=>true){return Array.isArray(list)&&list.length===limit&&list.every((k,i)=>Object.hasOwn(db,k)&&allow(k)&&(!list.slice(0,i).includes(k)||repeatable(db[k])));}
function creationMax(lv,pb,sub){return lv?pb*(lv>=18?5:lv>=13?4:lv>=7?3:2)+(sub==='Magic'&&lv>=3?Math.floor(lv/2):0):0;}
function creationPools(lv,pb,sub){let a={General:creationMax(lv,Math.max(0,pb),sub)};if(lv>=3){let k={Armor:'Armor / shield',Curse:'Curse',Potion:'Potion / poison',Tattoo:'Creature',Weapon:'Weapon',Scroll:'Scroll'}[sub];if(k)a[k]=k==='Scroll'?Infinity:Math.ceil(lv/2);}return a;}
function allowedCreationPools(pools,name,isWeapon){return Object.keys(pools).filter(k=>k==='General'||k==='Curse'||k==='Armor / shield'&&/armor|shield/i.test(name)||k==='Weapon'&&isWeapon||k==='Potion / poison'&&/potion|poison/i.test(name)||k==='Scroll'&&/scroll/i.test(name));}
const targetCap=(lv,sub)=>lv<2?0:1+Number(lv>=10)+Number(lv>=18)+(sub==='Urban'&&lv>=3?Math.floor(lv/2):0);
return {shapeLimit,adhesionLimit,pacts,freePact,pactSlots,eligible,prerequisite,repeatable,validList,creationMax,creationPools,allowedCreationPools,targetCap};})();

;
if(typeof crypto.randomUUID!=="function"){crypto.randomUUID=function(){const a=crypto.getRandomValues(new Uint8Array(16));a[6]=(a[6]&15)|64;a[8]=(a[8]&63)|128;const h=Array.from(a,x=>x.toString(16).padStart(2,"0")).join("");return h.slice(0,8)+"-"+h.slice(8,12)+"-"+h.slice(12,16)+"-"+h.slice(16,20)+"-"+h.slice(20);}}