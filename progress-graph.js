// Interactive progress graph: one numbered panel per task, one block per step.
// Set window.PG, add <div id="g"></div>, then load this file.
// PG = {now, last: 'YYYY-MM-DDTHH:MM', place, needs, since, tasks: [{n: name, now, next, w: [tasks it waits for, from 0], s: steps}]}
// A step is [state, name, finish time]. State: d done, n in progress, y needs you, t to do.
{
const D=window.PG,css=document.createElement('style');
css.textContent=`
#g{position:relative;color:var(--text-primary);font-size:14px;line-height:1.45}
#g *{box-sizing:border-box}
#g button{font:inherit;color:inherit;background:none;border:0;padding:0;margin:0;cursor:pointer;text-align:left}
#g :focus-visible{outline:2px solid var(--text-accent);outline-offset:2px;border-radius:4px}
#g .box{border:1px solid var(--border);border-radius:8px;padding:10px 14px;margin-bottom:10px}
#g .task{background:var(--surface-1);padding:4px 14px 12px}
#g .row{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
#g .dim{color:var(--text-secondary)}
#g .row button{border:1px solid var(--border);border-radius:16px;padding:5px 12px;min-height:32px}
#g .row button[aria-pressed=true]{border-color:var(--text-accent);color:var(--text-accent);font-weight:600}
#g .row button:disabled{opacity:.5;cursor:default}
#g .head{display:flex;gap:10px;width:100%;min-height:40px;align-items:center}
#g .head b{flex:1;min-width:0}
#g .head .dim{flex:none}
#g .bar{display:flex;gap:4px;margin-bottom:4px}
#g .bar button{flex:1;padding:6px 0}
#g .bar i{display:block;height:12px;border-radius:3px;border:1px solid var(--border)}
#g .bar button:hover i{border-color:var(--text-primary)}
#g ol{list-style:none;margin:10px 0 0;padding:8px 0 0;border-top:1px solid var(--border)}
#g li{display:grid;grid-template-columns:14px minmax(0,1fr) auto;gap:8px;padding:4px 6px;border-radius:6px}
#g li.on{outline:1px solid var(--text-primary)}
#g li i{width:12px;height:12px;margin-top:4px;border-radius:3px;border:1px solid var(--border)}
#g input{width:100%;height:32px;margin:0 0 8px;accent-color:var(--text-accent)}
#g #gp{position:absolute;z-index:9;max-width:min(280px,100%);padding:7px 11px;border-radius:8px;background:var(--text-primary);pointer-events:none}
#gp b,#gp div{color:var(--surface-1)}
`;
document.head.append(css);
const C={d:'var(--text-success)',n:'var(--text-warning)',y:'var(--text-accent)',t:'transparent'},
 W={d:'done',n:'in progress',y:'needs you',t:'to do'},g=document.getElementById('g'),
 e=x=>String(x).replace(/[&<>"]/g,c=>'&#'+c.charCodeAt()+';'),
 full=x=>x&&(x.length<6?D.now.slice(0,11)+x:x),
 day=x=>+x.slice(8,10)+' '+'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ')[x.slice(5,7)-1]+', '+x.slice(11),
 say=x=>x.slice(0,10)==D.now.slice(0,10)?x.slice(11):day(x);
D.tasks.forEach(t=>t.s.forEach(s=>s[2]=full(s[2])));
const stops=[...new Set(D.tasks.flatMap(t=>t.s.map(s=>s[2]).filter(Boolean)))].sort(),
 kind=t=>t.s.some(s=>s[0]=='y')?'y':t.s.every(s=>s[0]=='d')?'d':t.s.some(s=>s[0]!='t')?'n':'t',
 F=[['a','All'],['y','Needs you'],['n','Under way'],['t','Not started'],['d','Finished']],
 open=new Set(D.tasks.flatMap((t,i)=>kind(t)=='y'?[i]:[]));
let f='a',at=stops.length,on='';
g.innerHTML=`<div class="box" style="${D.needs?'border-color:var(--text-accent)':''}"><b style="color:var(--text-${D.needs?'accent':'success'})">Needs you:</b> ${e(D.needs||'nothing right now')}</div>
${D.since?`<div style="margin-bottom:10px"><b>Since the last graph (${say(D.last)}):</b> ${e(D.since)}</div>`:''}
<div class="dim" style="margin-bottom:10px">Last update: <b style="color:var(--text-primary)">${day(D.now)}</b> (${e(D.place)}). One block per step: ${['d','n','y'].map(k=>`<span style="color:${C[k]}">${W[k]}</span>`).join(', ')}, to do.</div>
<div class="row" id="gf" style="margin-bottom:8px"></div>
<label class="dim" for="gr" id="gl"></label><input type="range" id="gr" min="0" max="${stops.length}" value="${at}"><div id="gt"></div><div id="gp" role="tooltip" hidden></div>`;
const $=i=>document.getElementById(i);
function draw(){
 const past=at<stops.length,T=stops[at],st=s=>past?(s[0]=='d'&&(!s[2]||s[2]<=T)?'d':'t'):s[0];
 $('gl').innerHTML=past?`Looking back: <b style="color:var(--text-primary)">${say(T)}</b>, finished steps only`:'Slide left to look back at earlier progress';
 $('gr').setAttribute('aria-valuetext',past?say(T):'now');
 $('gf').innerHTML=F.map(([k,l])=>{const c=k=='a'?D.tasks.length:D.tasks.filter(t=>kind(t)==k).length;return`<button data-f="${k}" aria-pressed="${f==k}"${c?'':' disabled'}>${l} ${c}</button>`}).join('')
  +`<button data-all>${open.size?'Close all':'Open all'}</button>`;
 $('gt').innerHTML=D.tasks.map((t,i)=>{
  if(f!='a'&&kind(t)!=f)return'';
  const o=open.has(i),n=t.s.filter(s=>st(s)=='d').length,nw=past?0:t.s.filter(s=>s[2]>D.last).length;
  return`<div class="box task" id="g${i}"><button class="head" data-o="${i}" aria-expanded="${o}"><span class="dim" aria-hidden="true">${o?'▾':'▸'}</span><b>${i+1}. ${e(t.n)}</b><span class="dim">${n} of ${t.s.length} done${nw?`, <span style="color:var(--text-success)">${nw} new</span>`:''}</span></button>
<div class="bar">${t.s.map((s,j)=>`<button data-s="${i}-${j}" aria-label="Step ${j+1}, ${W[st(s)]}: ${e(s[1])}"><i style="background:${C[st(s)]}"></i></button>`).join('')}</div>
${past?'':`<div><span style="color:var(--text-warning)">Now:</span> ${e(t.now)}</div><div class="dim">Next: ${e(t.next)}</div>`}
${t.w&&!past?`<div class="row" style="margin-top:8px"><span class="dim">Waits for</span>${t.w.map(k=>`<button data-j="${k}">${k+1}. ${e(D.tasks[k].n.split(', for ')[0])}</button>`).join('')}</div>`:''}
${o?`<ol>${t.s.map((s,j)=>{const k=st(s);return`<li class="${on==i+'-'+j?'on':''}"><i style="background:${C[k]}"></i><span>${e(s[1])}</span><span class="dim">${k=='d'?(s[2]>D.last&&!past?'<span style="color:var(--text-success)">new</span> ':'')+(s[2]?say(s[2]):'done'):W[k]}</span></li>`}).join('')}</ol>`:''}</div>`}).join('');
}
g.addEventListener('click',v=>{const b=v.target.closest('button');if(!b)return;const d=b.dataset;let q;
 if(d.f)f=d.f,q=`[data-f=${f}]`;
 else if('all'in d)open.size?open.clear():D.tasks.forEach((_,i)=>open.add(i)),on='',q='[data-all]';
 else if(d.o)open.delete(+d.o)||open.add(+d.o),q=`[data-o="${d.o}"]`;
 else if(d.s)open.add(+d.s.split('-')[0]),on=on==d.s?'':d.s,q=`[data-s="${d.s}"]`;
 else if(d.j)f='a',open.add(+d.j),q=`[data-o="${d.j}"]`;
 draw();const x=g.querySelector(q);x.focus({preventScroll:true});if(d.j)$('g'+d.j).scrollIntoView({block:'nearest'})});
function tip(v){
 const b=v.target.closest?.('[data-s]'),p=$('gp');p.hidden=!b;if(!b)return;
 const[i,j]=b.dataset.s.split('-'),t=D.tasks[i],s=t.s[j],past=at<stops.length,k=past&&!(s[0]=='d'&&(!s[2]||s[2]<=stops[at]))?'t':s[0];
 p.innerHTML=`<b>${e(s[1])}</b><div>Step ${+j+1} of ${t.s.length}, ${W[k]}${k=='d'&&s[2]?' at '+say(s[2]):''}</div>`;
 const G=g.getBoundingClientRect(),B=b.getBoundingClientRect(),y=B.top-G.top-p.offsetHeight-2;
 p.style.left=Math.max(0,Math.min(B.left-G.left+B.width/2-p.offsetWidth/2,G.width-p.offsetWidth))+'px';
 p.style.top=(y<0?B.bottom-G.top+2:y)+'px'}
g.addEventListener('pointerover',tip);g.addEventListener('focusin',tip);
g.addEventListener('pointerleave',()=>$('gp').hidden=true);g.addEventListener('focusout',()=>$('gp').hidden=true);
g.addEventListener('keydown',v=>{if(v.key=='Escape')$('gp').hidden=true});
$('gr').addEventListener('input',v=>{at=+v.target.value;draw()});
draw();
}
