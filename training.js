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
