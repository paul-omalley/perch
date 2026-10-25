const $=id=>document.getElementById(id);
const tl=gsap.timeline({paused:true});
function E(p,html,cls,style){const d=document.createElement('div');if(cls)d.className=cls;if(style)d.style.cssText=style;d.innerHTML=html||'';p.appendChild(d);return d}
function I(p,src,style,cls){const i=document.createElement('img');i.src=src;i.style.cssText=style||'';if(cls)i.className=cls;p.appendChild(i);return i}
function bg(s,gx,gy,col,gs){E(s,'','glow',`left:${gx-gs/2}px;top:${gy-gs/2}px;width:${gs}px;height:${gs}px;background:${col};opacity:.4`);E(s,'','vig');E(s,'','grain')}
function ap(el,t0,t1,from,dur,ease){tl.fromTo(el,Object.assign({opacity:0},from||{y:30}),{opacity:1,x:0,y:0,scale:1,rotation:0,duration:dur||.35,ease:ease||'power3.out'},t0);if(t1)tl.to(el,{opacity:0,duration:.14,ease:'power1.in'},t1-.14)}
function shot(s,src,x,y,w,regions){const h=w*800/1400,sc=w/1400;const wrap=E(s,'','shotwrap',`left:${x}px;top:${y}px;width:${w}px;height:${h}px`);const base=I(wrap,src);const hls=[],rings=[];
  (regions||[]).forEach(r=>{const hl=E(wrap,'','hl');const im=I(hl,src);im.style.clipPath=`inset(${r[1]*sc}px ${w-r[2]*sc}px ${h-r[3]*sc}px ${r[0]*sc}px round 14px)`;hls.push(hl);
    const ring=E(wrap,'','hlring',`left:${r[0]*sc-6}px;top:${r[1]*sc-6}px;width:${(r[2]-r[0])*sc+12}px;height:${(r[3]-r[1])*sc+12}px`);rings.push(ring)});
  return {wrap,base,hls,rings,sc,h,w,regions}}
function zoomTo(sh,i,t,Z,k){const r=sh.regions[i],sc=sh.sc,cx=(r[0]+r[2])/2*sc,cy=(r[1]+r[3])/2*sc;tl.to(sh.wrap,{scale:Z,x:-Z*(cx-sh.w/2)*(k||.7),y:-Z*(cy-sh.h/2)*(k||.7),duration:.7,ease:'power2.inOut'},t)}
function zoomOut(sh,t){tl.to(sh.wrap,{scale:1,x:0,y:0,duration:.6,ease:'power2.inOut'},t)}
const D=n=>`assets/img/${n}.png`;

/* ---------- S1 cold open 0 - 8.73 ---------- */
(function(){const s=$('s1');bg(s,1300,540,'#0E4A5A',900);
 const slots=[[.55,'A TRACKBALL.','IST-Pro',null],[1.64,'A MOUSE.','MX-Master-3S',null],[2.73,'A KEYBOARD.','alice','shot'],[3.82,'A STREAM DECK.','sd',null],[4.91,'A TALK TO GIVE.','presenting','shot']];
 slots.forEach((sl,i)=>{const t0=sl[0],t1=t0+1.09;
  const g=E(s,'','ghost');
  if(sl[2]==='sd'){['keepawake-on','mirror-on','cursorring-on','focusdim-on','zoom','workspace'].forEach((n,k)=>{E(g,`<img src="assets/sd/${n}.svg" style="width:100%;height:100%">`,'key',`left:${1530+(k%2)*190}px;top:${200+Math.floor(k/2)*190}px;width:170px;height:170px`)});}
  else if(sl[3]==='shot'){I(g,D(sl[2]),'position:absolute;left:880px;top:250px;width:960px;border-radius:18px')}
  else if(sl[2]==='MX-Master-3S'){I(g,D(sl[2]),'position:absolute;left:1180px;top:140px;height:800px')}
  else {I(g,D(sl[2]),'position:absolute;left:1000px;top:230px;width:780px')}
  const t=E(s,sl[1],'big','left:110px;top:380px;font-size:250px;opacity:0');
  const k=E(s,'0'+(i+1)+' / 05','mono','left:116px;top:330px;font-size:28px;opacity:0');
  tl.fromTo(g,{opacity:0,x:60,scale:1.04},{opacity:.38,x:0,scale:1,duration:.5,ease:'power2.out'},t0);tl.to(g,{opacity:0,duration:.12},t1-.12);
  ap(t,t0,t1,{x:-90,y:0},.3,'power4.out');ap(k,t0+.05,t1,{y:-14},.3)});
 const f=E(s,'AND FOUR APPS<br>TO RUN THEM.','big','left:110px;top:200px;font-size:250px;opacity:0;line-height:.9');
 ap(f,6.0,8.1,{y:40},.4,'power4.out');
 const names=['ELECOM MOUSE ASSISTANT','LOGI OPTIONS+','G HUB','SCROLL REVERSER'];let cx=114;
 names.forEach((n,i)=>{const w=n.length*27+54;const c=E(s,n,'mono',`left:${cx}px;top:760px;font-size:28px;color:#F4EEE6;border:2px solid #5d7f86;border-radius:10px;padding:12px 22px;opacity:0`);cx+=w+22;
  ap(c,6.5+i*.3,8.1,{y:24},.28);const st=E(s,'','abs',`left:${cx-w-22+0}px;top:795px;width:${w}px;height:5px;background:#FF8A5B;transform-origin:left;opacity:0`);
  tl.fromTo(st,{opacity:1,scaleX:0},{scaleX:1,duration:.18,ease:'power2.out'},7.25+i*.13);tl.set(st,{opacity:0},8.1)});
})();

/* ---------- S2 title 8.73 - 13.1 ---------- */
(function(){const s=$('s2');bg(s,640,540,'#1B7488',1100);
 const ic=E(s,'','abs','left:170px;top:250px;width:560px;height:560px');
 const sq=E(ic,'','abs','inset:0;border-radius:126px;background:linear-gradient(160deg,#1c6f82,#0a3340);box-shadow:0 40px 120px rgba(0,0,0,.6),0 0 140px rgba(255,138,91,.25)');
 const mo=I(ic,D('mouse'),'position:absolute;inset:0;width:100%;height:100%');
 const bi=I(ic,D('bird'),'position:absolute;inset:0;width:100%;height:100%');
 tl.fromTo(sq,{scale:.6,opacity:0},{scale:1,opacity:1,duration:.5,ease:'back.out(1.6)'},8.73);
 tl.fromTo(mo,{y:60,opacity:0},{y:0,opacity:1,duration:.4,ease:'power3.out'},8.78);
 tl.fromTo(bi,{y:-760,rotation:-14,opacity:1},{y:0,rotation:0,duration:.55,ease:'bounce.out'},8.73);
 const t=E(s,'PERCH','big','left:790px;top:200px;font-size:470px;opacity:0');
 tl.fromTo(t,{opacity:0,x:140,scale:1.12},{opacity:1,x:0,scale:1,duration:.5,ease:'expo.out'},8.82);
 const bar=E(s,'','abs','left:800px;top:735px;width:880px;height:6px;background:#FF8A5B;transform-origin:left');tl.fromTo(bar,{scaleX:0},{scaleX:1,duration:.6,ease:'power3.inOut'},9.3);
 const sub=E(s,'PERIPHERAL AND PRESENTATION MANAGER','mono','left:800px;top:770px;font-size:33px;color:#F4EEE6;opacity:0');ap(sub,9.4,null,{y:20},.4);
 const l2=E(s,'A MENU-BAR APP · MAC AND WINDOWS','mono','left:800px;top:830px;font-size:30px;opacity:0');ap(l2,10.5,null,{y:20},.4);
 tl.to([ic,t,bar,sub,l2],{opacity:0,duration:.1},13.0);
})();

/* ---------- S3 home 13.1 - 21.83 ---------- */
(function(){const s=$('s3');bg(s,1400,700,'#0E4A5A',1000);
 const ti=E(s,'ONE HOME.','big','left:100px;top:90px;font-size:230px;opacity:0');ap(ti,13.15,null,{x:-80,y:0},.4,'power4.out');
 const sh=shot(s,D('home'),340,400,1500,[[190,70,640,125],[190,200,1195,475],[190,525,1195,750]]);
 tl.fromTo(sh.wrap,{y:260,scale:.94,opacity:0},{y:0,scale:1,opacity:1,duration:.7,ease:'expo.out'},13.15);
 tl.fromTo(sh.base,{filter:'brightness(1)'},{filter:'brightness(.42)',duration:.4},14.0);
 const pt=[['LIVE STATUS',14.4,16.0],['ONE CLICK TO SWITCH IT ON OR OFF',16.1,18.4],['PRESENTING · SHARED SETTINGS · YOUR DEVICES',18.5,20.5]];
 pt.forEach((p,i)=>{const hl=sh.hls[i],rg=sh.rings[i];
  tl.fromTo(hl,{opacity:0},{opacity:1,duration:.3},p[1]);tl.to(hl,{opacity:i==2?1:0,duration:.2},p[2]);
  tl.fromTo(rg,{opacity:0,scale:1.04},{opacity:1,scale:1,duration:.3},p[1]);tl.to(rg,{opacity:0,duration:.2},p[2]);
  const pill=E(s,p[0],'pill',`left:960px;top:150px;opacity:0`);ap(pill,p[1],p[2],{y:-24},.3);zoomTo(sh,i,p[1]-.1,i==0?1.25:1.12,.5)});
 tl.to(sh.hls[2],{opacity:1,duration:.01},20.5);
 tl.to(sh.base,{filter:'brightness(1)',duration:.5},20.6);
 zoomOut(sh,20.55);
})();
