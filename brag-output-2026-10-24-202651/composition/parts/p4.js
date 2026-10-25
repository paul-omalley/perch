/* ---------- S7 workspaces + details 61.1 - 69.8 ---------- */
(function(){const s=$('s7');bg(s,1100,700,'#0E4A5A',1100);
 const a=E(s,'ONE CLICK.<br>YOUR WHOLE SETUP.','big','left:100px;top:70px;font-size:190px;opacity:0;line-height:.92');ap(a,61.15,64.3,{x:-80,y:0},.4,'power4.out');
 const w=shot(s,D('wsdrag'),700,470,1200,[[345,415,1055,645]]);
 tl.fromTo(w.wrap,{y:240,opacity:0},{y:0,opacity:1,duration:.55,ease:'expo.out'},61.15);
 tl.fromTo(w.base,{filter:'brightness(1)'},{filter:'brightness(.45)',duration:.4},62.0);
 tl.fromTo(w.hls[0],{opacity:0},{opacity:1,duration:.3},62.2);tl.fromTo(w.rings[0],{opacity:0},{opacity:1,duration:.3},62.2);
 const p=E(s,'RUN ONE. NOTHING QUITS.','pill','left:110px;top:640px;opacity:0;font-size:28px');ap(p,62.3,64.3,{x:-40,y:0},.3);
 tl.to([w.wrap,w.rings[0]],{opacity:0,duration:.1},64.35);
 const c=E(s,'COMMAND-K.','big','left:100px;top:90px;font-size:210px;opacity:0');ap(c,64.4,66.55,{x:-80,y:0},.35,'power4.out');
 const k=E(s,'ANY SETTING. ANY COMMAND.','pill','left:110px;top:410px;opacity:0');ap(k,64.7,66.55,{y:-20},.3);
 const pa=shot(s,D('pal-wrap'),860,480,1100,[]);tl.fromTo(pa.wrap,{scale:.9,opacity:0},{scale:1,opacity:1,duration:.4,ease:'back.out(1.4)'},64.4);tl.to(pa.wrap,{opacity:0,duration:.1},66.6);
 const m=E(s,'MACROS.','big','left:100px;top:90px;font-size:210px;opacity:0');ap(m,66.6,68.1,{x:-80,y:0},.3,'power4.out');
 const mk=E(s,'KEYS · TEXT · WAITS · CLICKS','pill','left:110px;top:410px;opacity:0');ap(mk,66.65,68.1,{y:-20},.3);
 const ms=shot(s,D('macros'),900,500,1050,[]);tl.fromTo(ms.wrap,{x:200,opacity:0},{x:0,opacity:1,duration:.4,ease:'expo.out'},66.6);tl.to(ms.wrap,{opacity:0,duration:.1},68.12);
 const u=E(s,'UNDO.<br>NOT “ARE YOU SURE?”','big','left:110px;top:240px;font-size:260px;opacity:0;line-height:.9');ap(u,68.15,69.8,{y:60},.35,'expo.out');
 const u2=E(s,'DRAG TO REORDER · LIVE PREVIEWS','mono','left:116px;top:900px;font-size:34px;color:#F4EEE6;opacity:0');ap(u2,68.6,69.75,{y:20},.3);
})();

/* ---------- S8 stream deck 69.8 - 78.56 ---------- */
(function(){const s=$('s8');bg(s,700,640,'#124F61',1200);
 const T=E(s,'22 BUTTONS.','big','left:110px;top:80px;font-size:200px;opacity:0');ap(T,69.85,78.4,{x:-80,y:0},.4,'power4.out');
 const sub=E(s,'STREAM DECK PLUGIN 1.1.0 · SHORTCUTS · CLI · PERCH:// LINKS','mono','left:116px;top:290px;font-size:28px;opacity:0');ap(sub,70.2,78.4,{y:-10},.4);
 const names=['keepawake','focusdim','hidedesktop','mirror','keystrokes','cursorring','cursorwrap','autohidecursor','spotlight','alwaysontop','pause','scrolldirection','smoothscroll','zoom','draw','mousejump','breaktimer','workspace','runaction','command','keycaps','keysound'];
 const single=['scrolldirection','zoom','draw','mousejump','workspace','runaction','command'];
 const dev=E(s,'','abs','left:90px;top:345px;width:1070px;height:720px;border-radius:44px;background:linear-gradient(160deg,#1a1e22,#0a0c0e);box-shadow:0 50px 120px rgba(0,0,0,.7),inset 0 0 0 3px #2a3036');
 tl.fromTo(dev,{y:120,opacity:0},{y:0,opacity:1,duration:.6,ease:'expo.out'},69.85);
 const keys={};const sz=150,gap=24,ox=38,oy=40;
 names.forEach((n,i)=>{const c=i%6,r=Math.floor(i/6);const k=E(dev,'','key',`left:${ox+c*(sz+gap)}px;top:${oy+r*(sz+gap)}px;width:${sz}px;height:${sz}px;border-radius:22px`);
  const off=single.includes(n)?n:n+'-off';I(k,`assets/sd/${off}.svg`);
  let on=null;if(!single.includes(n)){on=I(k,`assets/sd/${n}-on.svg`);on.className='on'}
  const fx=E(k,'','keyfx');fx.style.inset='0';fx.style.borderRadius='22px';
  keys[n]={k,on,fx};
  tl.fromTo(k,{scale:.6,opacity:0},{scale:1,opacity:1,duration:.3,ease:'back.out(1.8)'},70.05+i*.04)});
 function press(n,t){const o=keys[n];tl.fromTo(o.k,{scale:1},{scale:.9,duration:.08,yoyo:true,repeat:1,ease:'power2.out'},t);
  tl.fromTo(o.fx,{opacity:1,scale:1},{opacity:0,scale:1.18,duration:.5,ease:'power2.out'},t);
  if(o.on)tl.fromTo(o.on,{opacity:0},{opacity:1,duration:.15},t+.05)}
 // right-hand screen showing what each press does
 const scr=E(s,'','abs','left:1210px;top:385px;width:620px;height:580px;border-radius:30px;overflow:hidden;background:#161c20;box-shadow:0 40px 100px rgba(0,0,0,.6),0 0 0 3px #232b31');
 tl.fromTo(scr,{opacity:0,x:120},{opacity:1,x:0,duration:.5,ease:'expo.out'},70.1);
 const lab=(txt,t0,t1)=>{const l=E(scr,txt,'cap',`left:30px;top:26px;font-size:32px;opacity:0;color:#FF8A5B`);ap(l,t0,t1,{y:-10},.2);return l};
 // 1 keep awake
 press('keepawake',70.9);lab('KEEP AWAKE',70.95,72.0);
 const ka=E(scr,'<div style="font-family:League Gothic;font-size:150px;line-height:.9">UNTIL<br>17:00</div>','abs','left:40px;top:150px;opacity:0;color:#F4EEE6');ap(ka,71.0,72.0,{y:30},.25);
 // 2 cursor ring
 press('cursorring',72.0);lab('CURSOR RING',72.05,73.1);
 const rg=E(scr,'','abs','left:210px;top:260px;width:200px;height:200px;border-radius:50%;border:8px solid #2F6BFF;box-shadow:0 0 70px #2F6BFF;opacity:0');ap(rg,72.05,73.1,{scale:.3,y:0},.35,'back.out(2)');
 // 3 keystrokes
 press('keystrokes',73.1);lab('KEYSTROKES',73.15,74.2);
 const kc=I(scr,D('caps'),'position:absolute;left:30px;top:230px;width:560px;border-radius:20px;opacity:0');ap(kc,73.15,74.2,{y:30},.25);
 // 4 mirror
 press('mirror',74.2);lab('MIRROR',74.25,75.3);
 const mc=I(scr,D('mirrorcircle'),'position:absolute;left:130px;top:170px;width:360px;border-radius:50%;opacity:0');ap(mc,74.25,75.3,{scale:.5,y:0},.3,'back.out(1.6)');
 // 5 focus dim
 press('focusdim',75.3);lab('FOCUS DIM',75.35,76.4);
 const win=E(scr,'','abs','left:130px;top:190px;width:360px;height:260px;border-radius:14px;background:#2d3640;box-shadow:0 0 0 3px #F4EEE6;opacity:0');ap(win,75.3,76.4,{scale:.9,y:0},.25);
 const dim=E(scr,'','abs','inset:0;background:rgba(0,0,0,.6);opacity:0');tl.fromTo(dim,{opacity:0},{opacity:1,duration:.3},75.35);tl.to(dim,{opacity:0,duration:.1},76.35);
 // 6 workspace
 press('workspace',76.4);lab('WORKSPACE: CONFERENCE TALK',76.45,78.5);
 const wins=[['KEYNOTE',30,100,360,250],['ZOOM',410,100,180,120],['SLACK',410,236,180,114],['NOTES',30,366,560,150]];
 wins.forEach((w,i)=>{const d=E(scr,w[0],'cap',`left:${w[1]}px;top:${w[2]}px;width:${w[3]}px;height:${w[4]}px;box-sizing:border-box;border:3px solid #F4EEE6;border-radius:12px;background:#27323b;font-size:28px;padding:10px;opacity:0`);
  ap(d,76.5+i*.2,78.5,{y:60,scale:.85},.35,'back.out(1.5)')});
 const cap=E(s,'WORKSPACE KEY LAUNCHES A LAYOUT','mono','left:1210px;top:990px;font-size:28px;color:#F4EEE6;opacity:0');ap(cap,76.5,78.5,{y:10},.3);
 // idle keys light up in rhythm while waiting
 ['cursorwrap','autohidecursor','alwaysontop','smoothscroll','keycaps'].forEach((n,i)=>{const t=71.6+i*.545*2;press(n,t)});
})();

/* ---------- S9 final 78.56 - 86.5 ---------- */
(function(){const s=$('s9');bg(s,700,540,'#1B7488',1200);
 tl.fromTo($('fl'),{opacity:.8},{opacity:0,duration:.4,immediateRender:false},78.56);
 const ic=E(s,'','abs','left:170px;top:200px;width:560px;height:560px');
 const sq=E(ic,'','abs','inset:0;border-radius:126px;background:linear-gradient(160deg,#1c6f82,#0a3340);box-shadow:0 40px 120px rgba(0,0,0,.6),0 0 160px rgba(255,138,91,.3)');
 I(ic,D('mouse'),'position:absolute;inset:0;width:100%;height:100%');const bi=I(ic,D('bird'),'position:absolute;inset:0;width:100%;height:100%');
 tl.fromTo(ic,{scale:.7,opacity:0},{scale:1,opacity:1,duration:.5,ease:'back.out(1.7)'},78.56);
 tl.fromTo(bi,{y:-60},{y:0,duration:.6,ease:'bounce.out'},78.62);
 tl.to(bi,{y:-26,rotation:-4,duration:.35,yoyo:true,repeat:1,ease:'power2.out'},82.0);
 const t=E(s,'PERCH','big','left:790px;top:150px;font-size:470px;opacity:0');tl.fromTo(t,{opacity:0,x:140,scale:1.12},{opacity:1,x:0,scale:1,duration:.5,ease:'expo.out'},78.65);
 const bar=E(s,'','abs','left:800px;top:685px;width:880px;height:6px;background:#FF8A5B;transform-origin:left');tl.fromTo(bar,{scaleX:0},{scaleX:1,duration:.6,ease:'power3.inOut'},79.2);
 const L=[['PERIPHERAL AND PRESENTATION MANAGER',79.4,33,'#F4EEE6'],['VERSION 2.8.1 · MACOS AND WINDOWS',80.6,30,'#F4EEE6'],['BACK UP AND SYNC YOUR MACS AND PCS',81.8,28,null],["BY PAUL O'MALLEY",83.0,28,null]];
 L.forEach((l,i)=>{const e=E(s,l[0],'mono',`left:800px;top:${690+i*60}px;font-size:${l[2]}px;opacity:0;${l[3]?'color:'+l[3]:''}`);ap(e,l[1],null,{y:20},.4)});
 tl.to(s,{scale:1.03,duration:7,ease:'none'},79.2);
})();

window.__timelines["main"]=tl;
