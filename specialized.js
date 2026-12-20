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