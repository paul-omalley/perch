/* ---------- S4 mice 21.83 - 34.9 ---------- */
(function(){const s=$('s4');bg(s,1000,700,'#0E4A5A',1100);
 const T1=E(s,'EVERY BUTTON.','big','left:100px;top:70px;font-size:190px;opacity:0');
 const T2=E(s,'EVERY MOUSE.','big','left:100px;top:70px;font-size:190px;opacity:0');
 ap(T1,21.9,28.3,{x:-80,y:0},.4,'power4.out');ap(T2,28.4,34.8,{x:-80,y:0},.4,'power4.out');
 function ms(src,t0,t1,regions,pills){
  const sh=shot(s,D(src),480,430,1380,regions);
  tl.fromTo(sh.wrap,{x:240,opacity:0,scale:.95},{x:0,opacity:1,scale:1,duration:.5,ease:'expo.out'},t0);
  tl.fromTo(sh.base,{filter:'brightness(1)'},{filter:'brightness(.42)',duration:.4},t0+.7);
  tl.to(sh.wrap,{opacity:0,duration:.1},t1-.1);
  pills.forEach((p,i)=>{const hl=sh.hls[p[3]],rg=sh.rings[p[3]];
   tl.fromTo(hl,{opacity:0},{opacity:1,duration:.3},p[1]);tl.to(hl,{opacity:0,duration:.2},p[2]);
   tl.fromTo(rg,{opacity:0,scale:1.04},{opacity:1,scale:1,duration:.3},p[1]);tl.to(rg,{opacity:0,duration:.2},p[2]);
   const pl=E(s,p[0],'pill','left:110px;top:340px;opacity:0');ap(pl,p[1],p[2],{y:-20},.3);zoomTo(sh,p[3],p[1]-.1,p[3]==0?1.15:1.4)});
  tl.to(sh.wrap,{scale:1,x:0,y:0,duration:.4},t1-.6);tl.to(sh.base,{filter:'brightness(1)',duration:.3},t1-.5)}
 const R=[[205,60,835,790],[850,350,1135,440],[850,60,1135,690]];
 ms('istpro',21.9,28.4,R,[['ELECOM IST PRO · 12 CONTROLS',22.7,24.8,0],['BUTTON 6 · HIGHLIGHTER / MAGNIFIER · HOLD',24.9,26.9,1],['PER-APP PROFILES',27.0,28.3,2]]);
 ms('mx',28.4,31.65,R,[['LOGITECH MX MASTER 3S',29.1,31.5,0]]);
 ms('pro',31.65,34.9,R,[['LOGITECH G PRO X2 SUPERSTRIKE',32.35,34.8,0]]);
})();

/* ---------- S5 keyboards 34.9 - 43.65 ---------- */
(function(){const s=$('s5');bg(s,1000,700,'#12404E',1100);
 const T=E(s,'KEYBOARDS TOO.','big','left:100px;top:70px;font-size:190px;opacity:0');ap(T,35.0,42.0,{x:-80,y:0},.4,'power4.out');
 const v=shot(s,D('velvet'),480,430,1380,[[270,115,1315,200],[270,330,1315,590]]);
 tl.fromTo(v.wrap,{y:200,opacity:0},{y:0,opacity:1,duration:.5,ease:'expo.out'},35.0);
 tl.fromTo(v.base,{filter:'brightness(1)'},{filter:'brightness(.42)',duration:.4},35.5);
 [['ERGOHAVEN VELVET · VIAL',35.7,37.5,0],['EVERY KEY. EVERY LAYER.',37.6,39.4,1]].forEach(p=>{const hl=v.hls[p[3]],rg=v.rings[p[3]];
  tl.fromTo(hl,{opacity:0},{opacity:1,duration:.3},p[1]);tl.to(hl,{opacity:0,duration:.2},p[2]);
  tl.fromTo(rg,{opacity:0},{opacity:1,duration:.3},p[1]);tl.to(rg,{opacity:0,duration:.2},p[2]);
  const pl=E(s,p[0],'pill','left:110px;top:340px;opacity:0');ap(pl,p[1],p[2],{y:-20},.3);zoomTo(v,p[3],p[1]-.1,p[3]==0?1.5:1.3,.9)});
 tl.to(v.wrap,{opacity:0,duration:.1},39.5);
 const a=shot(s,D('alice'),480,430,1380,[[270,190,1330,560]]);
 tl.fromTo(a.wrap,{x:240,opacity:0},{x:0,opacity:1,duration:.45,ease:'expo.out'},39.5);
 tl.fromTo(a.base,{filter:'brightness(1)'},{filter:'brightness(.5)',duration:.3},39.9);
 tl.fromTo(a.hls[0],{opacity:0},{opacity:1,duration:.3},40.0);
 const pa=E(s,'KEY TESTER · TYPING TEST','pill','left:110px;top:340px;opacity:0');ap(pa,39.7,42.0,{y:-20},.3);
 tl.to([a.wrap,T],{opacity:0,duration:.12},42.05);
 const f=E(s,"THEN THERE'S<br>THE STAGE.",'big','left:110px;top:230px;font-size:330px;opacity:0;line-height:.9');ap(f,42.15,43.62,{y:50},.35,'power4.out');
})();

/* ---------- S6 presenting 43.65 - 61.1 ---------- */
(function(){const s=$('s6');bg(s,1100,600,'#0E4A5A',1200);
 tl.fromTo($('fl'),{opacity:.85},{opacity:0,duration:.45,ease:'power2.out',immediateRender:false},43.65);
 const T=E(s,'PRESENT.','big','left:100px;top:110px;font-size:300px;opacity:0');ap(T,43.65,45.8,{x:-120,y:0},.4,'expo.out');
 const pr=shot(s,D('presenting'),900,420,1100,[]);tl.fromTo(pr.wrap,{y:200,opacity:0,rotation:2},{y:0,opacity:1,rotation:0,duration:.6,ease:'expo.out'},43.7);tl.to(pr.wrap,{opacity:0,duration:.1},45.83);
 const pp=E(s,'TOOLS FOR SHOWING YOUR SCREEN.','pill','left:110px;top:560px;opacity:0;font-size:28px');ap(pp,44.1,45.8,{x:-40,y:0},.3);
 const bar=E(s,'','abs','left:0;top:0;width:1920px;height:8px;background:#FF8A5B;transform-origin:left');tl.fromTo(bar,{scaleX:0},{scaleX:1,duration:15.27,ease:'none'},45.83);tl.to(bar,{opacity:0,duration:.1},61.0);
 const L=[['CURSOR RING','ringprev',1000,'ring'],['KEYSTROKES','caps',900,'caps'],['MIRROR','mirrorcircle',520,'mir'],['ZOOM','tile-zoom',900,'tile'],['DRAW','tile-draw',900,'tile'],['BREAK TIMER','tile-breaktimer',900,'tile'],['FOCUS DIM','tile-focusdim',900,'tile'],['KEEP AWAKE','tile-keepawake',900,'tile'],['HIDE DESKTOP','tile-hidedesktop',900,'tile'],['ALWAYS ON TOP','tile-alwaysontop',900,'tile'],['CURSOR WRAP','tile-cursorwrap',900,'tile'],['AUTO HIDE','tile-autohide',900,'tile'],['MOUSE JUMP','tile-mousejump',900,'tile'],['FIND MY POINTER','',0,'spot']];
 L.forEach((it,i)=>{const t0=45.83+i*1.09,t1=t0+1.09,left=i%2==0;
  const lab=E(s,it[0]+'.','big',`left:110px;top:600px;font-size:300px;opacity:0`);
  const k=E(s,(i<9?'0':'')+(i+1)+' / 14','mono','left:116px;top:80px;font-size:30px;opacity:0');
  ap(lab,t0,t1,{x:left?-120:120,y:0,scale:1.12},.28,'expo.out');ap(k,t0+.04,t1,{y:-10},.25);
  let m;const rx=left?840:80;
  if(it[3]=='spot'){m=E(s,'','abs',`left:960px;top:90px;width:860px;height:420px;border-radius:26px;overflow:hidden;background:#1d2428;box-shadow:0 30px 90px rgba(0,0,0,.6)`);
   E(m,'','abs','inset:0;background:radial-gradient(circle at 50% 52%,rgba(255,255,255,.0) 70px,rgba(0,0,0,.78) 170px)');
   E(m,'<svg width="60" height="60" viewBox="0 0 24 24" style="position:absolute;left:402px;top:196px"><path d="M4 2l16 9-7 2-3 7z" fill="#fff" stroke="#000" stroke-width="1"/></svg>','abs','inset:0');
   const rg=E(m,'','abs','left:330px;top:120px;width:200px;height:200px;border-radius:50%;border:5px solid #FF8A5B;box-shadow:0 0 50px #FF8A5B');tl.fromTo(rg,{scale:.4,opacity:1},{scale:1.3,opacity:.0,duration:.7,ease:'power2.out'},t0+.1)}
  else{const w=it[2],img=I(s,D(it[1]),`position:absolute;width:${w}px;left:${it[3]=='mir'?1150:(left?920:900)}px;top:${it[3]=='mir'?60:(it[3]=='tile'?110:140)}px;${it[3]=='mir'?'border-radius:50%;box-shadow:0 0 90px rgba(255,138,91,.5)':'border-radius:26px;box-shadow:0 30px 90px rgba(0,0,0,.6),0 0 90px rgba(47,107,255,.35)'}`);img.style.opacity=0;m=img;}
  ap(m,t0+.02,t1,{x:left?160:-160,y:0,scale:.92,rotation:left?3:-3},.32,'expo.out')});
})();
