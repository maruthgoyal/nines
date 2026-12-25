// The rest day: asleep under your own quilt. Writes to /tmp/w/new
const S=require('./screens.js'),l=require('./lib.js');const{C,Cd,L,D,f}=l;const{svg,T,abs,save,FD,I,phone,btn}=S;
const list=[];const cl=(TH,c)=>TH===D?Cd[c]:C[c][0];
const g=(x,m,s)=>Math.exp(-((x-m)**2)/(2*s*s));
const W0=390,H0=272,BED=184;
const top=(x,b=0)=>BED-(50+b)*g(x,150,44)-28*g(x,212,34)-84*g(x,274,30)-22*g(x,322,26)-40*g(x,362,17)-4;
const hem=x=>H0-6+4*Math.sin(x/21+.6);
const edge=v=>98+10*v*v-7*Math.sin(v*3.1);           // the folded edge by the chin
const at=(u,v,b)=>{const x=edge(v)+(W0+26-edge(v))*u;const e=Math.pow(v,.86);return[x+3*Math.sin(v*5+u*9)*v,top(x,b)*(1-e)+hem(x)*e]};
// a straight-sided piece in the flat quilt becomes a bent one: walk its edges in small steps
const bend=(P,b)=>{const o=[];P.forEach((p,i)=>{const q=P[(i+1)%P.length],n=5;for(let k=0;k<n;k++){const t=k/n;o.push(at(p[0]+(q[0]-p[0])*t,p[1]+(q[1]-p[1])*t,b))}});return o};
function quilt(TH,days,b=0,cols=6,rows=4){let s='';
 for(let r=0;r<rows;r++)for(let c=0;c<cols;c++){const d=days[(r*cols+c)%days.length],cw=1/cols,rh=1/rows;
  l.polys(d.length,'rest'+r+c,1,1,.05).forEach((P,i)=>{const Q=bend(P.map(p=>[(c+p[0])*cw,(r+p[1])*rh]),b);
   s+=`<path d="${l.pth(Q)}" fill="${cl(TH,d[i])}" stroke="${TH.bg}" stroke-width="1.5" stroke-linejoin="round"></path>`})}
 return s}
function sleeper(TH,days,{w=390,b=0}={}){const dk=TH===D,sheet=dk?'#4A3B44':'#FFFFFF',matt=dk?'#33272E':'#E2D8DE',pil=dk?'#5B4A54':'#FFFFFF',sk=dk?'#F7F1F4':'#1D1519',st=dk?'#B3A4AD':'#6B5E66';let s='';
 s+=`<path d="M0 ${BED-6}H130V${H0-14}H0Z" fill="${matt}"></path><path d="M0 ${BED+10}H112" stroke="${st}" stroke-opacity=".55" stroke-width="1.6" stroke-dasharray="5 4" stroke-linecap="round"></path>`;
 s+=`<path d="M-8 ${BED-50}C10 ${BED-66} 26 ${BED-58} 40 ${BED-44}C54 ${BED-34} 84 ${BED-34} 98 ${BED-46}C112 ${BED-52} 122 ${BED-40} 118 ${BED-22}C116 ${BED-4} 108 ${BED+2} 94 ${BED+1}H-8Z" fill="${pil}"></path><path d="M-8 ${BED-9}H96" stroke="${st}" stroke-opacity=".45" stroke-width="1.6" stroke-dasharray="5 4" stroke-linecap="round"></path>`;
 s+=quilt(TH,days,b);
 // head on the pillow, chin over the sheet, eye closed
 s+=`<g transform="translate(77 ${BED-52}) rotate(9)"><ellipse rx="27" ry="21.5" fill="${sk}"></ellipse><path d="M-2 -9q5.5 5.5 11 0" fill="none" stroke="${dk?'#1D1519':'#F3F0F2'}" stroke-width="2.2" stroke-linecap="round"></path></g>`;
 // the turned-down sheet
 const A=[],B=[];for(let i=0;i<=12;i++){const v=i/12,p=at(0,v,b);A.push([p[0]-9,p[1]-(i==0?-3:0)]);B.unshift([p[0]+9+3*Math.sin(v*6),at(.04,v,b)[1]])}
 s+=`<path d="${l.pth([...A,...B])}" fill="${sheet}" stroke="${TH.bg}" stroke-width="1.5" stroke-linejoin="round"></path>`;
 const M=[];for(let i=1;i<12;i++){const p=at(0,i/12,b);M.push([p[0]+1,p[1]])}s+=`<path d="${l.ln(...M)}" fill="none" stroke="${st}" stroke-width="1.6" stroke-dasharray="5 4" stroke-linecap="round"></path>`;
 // three stitched z's
 [[104,88,11],[124,60,15],[150,26,20]].forEach(([x,y,z])=>{s+=`<path d="M${x} ${y}h${z}l${-z} ${z}h${z}" fill="none" stroke="${st}" stroke-width="${f(1.6+z/20)}" stroke-dasharray="4.4 3.6" stroke-linecap="round" stroke-linejoin="round"></path>`});
 return svg(w,f(w*H0/W0),s,'','Someone asleep under a patchwork quilt').replace(/viewBox="[^"]*"/,`viewBox="0 0 ${W0} ${H0}"`)}
const mine=[['teal','pink','lilac','navy'],['teal','mustard','navy'],['pink','navy','lilac'],['crimson','sky','mustard','pink'],['teal','pink','navy'],['lilac','mustard','sky'],['navy','pink','teal','lilac'],['mustard','crimson','sky']];
const one=[['teal','navy'],['navy','teal'],['teal'],['navy']],fresh=[['pink','teal','mustard']];
const GO='<path d="M9 5l7 7-7 7" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>';
const chev=s=>`<svg width="${s}" height="${s}" viewBox="0 0 24 24" aria-hidden="true">${GO}</svg>`;
const {Xtabs}=S;const tabs=(TH,y,w)=>{const k=S.tabsAt;return ''};
const bar=(TH,on,y,w)=>abs(20,y,w-40,60,['today','quilt','plan','coach'].map(k=>`<div style="flex: 1; height: 52px; border-radius: 26px; background: ${k==on?(TH===D?'#4A3B44':TH.raise):'transparent'}; color: ${k==on?TH.ink:TH.soft}; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; font-size: 11px; font-weight: 600">${I(k,21)}${k[0].toUpperCase()+k.slice(1)}</div>`).join(''),`border-radius: 30px; background: ${TH===D?'rgba(48,36,43,.96)':'rgba(255,255,255,.96)'}; box-shadow: 0 8px 28px rgba(29,21,25,.16); display: flex; align-items: center; padding: 0 4px; box-sizing: border-box`);
const meal=(TH,z)=>`<div style="background: ${TH.card}; border-radius: 14px; padding: ${z>1?16:14}px 16px 16px">${T('Breakfast, 3 min to cook',f(15*z),{c:TH.soft})}<div style="display: flex; justify-content: space-between; align-items: center">${T('Pea protein smoothie',f(24*Math.min(z,1.5)),{d:1,w:700,st:'margin-top: 2px'})}<span style="color: ${TH.soft}">${chev(20)}</span></div>${T('About 55 g protein',f(15*z),{c:TH.soft,st:'margin-top: 3px'})}<div style="display: flex; ${z>1?'flex-direction: column; ':''}gap: 8px; margin-top: 14px">${[['Ate it',TH.ink,TH.bg],['Something else',TH.raise,TH.ink]].map(([t,a,c])=>btn(t,a,{h:z>1?64:50,s:f(18*Math.min(z,1.5)),ink:c}).replace('flex: 1',z>1?'flex: none':'flex: 1')).join('')}</div></div>`;
function today(TH,days,{w=390,h=844,z=1,pt=62,line='Rest up. Lower A is next, tomorrow.'}={}){const art=f(w*H0/W0);
 return`<div style="position: relative; width: ${w}px; height: ${h}px; overflow: hidden; background: ${TH.bg}; color: ${TH.ink}; font-family: -apple-system, Inter, 'Helvetica Neue', sans-serif; font-size: 17px; line-height: 1.35"><div style="padding: ${pt}px 20px 0; display: flex; justify-content: space-between; align-items: center">${T('Friday',f(36*Math.min(z,1.45)),{d:1})}<div style="font-family: ${FD}; font-weight: 900; font-size: 34px">87.5<span style="font-size: .5em">%</span></div></div><div style="margin-top: 10px">${sleeper(TH,days,{w})}</div><div style="padding: 14px 20px 0">${T('Nothing due today',f(26*Math.min(z,1.5)),{d:1,w:700})}${T(line,f(16*z),{c:TH.soft,st:'margin-top: 4px'})}</div><div style="padding: 20px 20px 0">${meal(TH,z)}</div>${bar(TH,'today',h-80,w)}</div>`}
const put=(file,title,w,h,html)=>{save(file+'.dc.html',title,w,h,html);list.push([file,w,h,title])};
[[L,'',''],[D,'Night',' (dark)']].forEach(([TH,s,t])=>{
 put('TodayRest'+s,'Today: nothing due'+t,390,844,today(TH,mine));
 put('RestSmall'+s,'Nothing due: iPhone SE'+t,375,667,today(TH,mine,{w:375,h:667,pt:30}));
 // the small places
 const lab=(a,b)=>T(a,20,{d:1,w:700})+T(b,15,{c:TH.soft,st:'margin: 2px 0 10px'});
 const row=(art,a,b,d)=>`<div style="display: flex; align-items: center; gap: 16px; margin: 0 -20px; padding-right: 20px">${art}<div style="flex: 1">${T(a,20,{d:1,w:700})}${T(b,15,{c:TH.soft})}</div>${T(d,15,{c:TH.soft,w:600})}</div>`;
 const fold=(w,h)=>sleeper(TH,mine).replace(/width="[^"]*" height="[^"]*" viewBox="[^"]*"/,`width="${w}" height="${h}" viewBox="208 84 111 108"`);
 put('RestStates'+s,'Nothing due: everywhere else'+t,390,905,`<div style="width: 390px; height: 905px; box-sizing: border-box; background: ${TH.bg}; color: ${TH.ink}; font-family: -apple-system, Inter, 'Helvetica Neue', sans-serif; padding: 24px 20px; display: flex; flex-direction: column; gap: 30px; overflow: hidden">
 <div>${lab('Nothing sewn yet','It borrows the cloths in the plan')}<div style="margin: 0 -20px">${sleeper(TH,fresh)}</div></div>
 <div>${lab('Two promises','Same drawing, fewer cloths')}<div style="margin: 0 -20px">${sleeper(TH,one)}</div></div>
 <div>${lab('A day off in Plan','The same quilt, close up')}${row(fold(74,72),'Rest day','Nothing due','Sun')}</div></div>`);
});
put('RestLarge','Nothing due: largest text',375,1180,today(L,mine,{w:375,h:1180,z:2.4,pt:30}));
require('fs').writeFileSync('/tmp/w/new/list5.json',JSON.stringify(list));
