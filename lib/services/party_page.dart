// The party's web pages (see docs/party-v2.md).
//
// [partyPageHtml]: what a browser / Discord's preview sees at the party
// link. [partyYouTubeHtml]: the YouTube player page the app's webview
// loads (`yt?v=…`).

String partyEsc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// [title] and [desc] are already HTML-escaped.
String partyPageHtml({required String title, required String desc}) {
  return '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title</title>
<meta property="og:title" content="$title">
<meta property="og:description" content="$desc">
<meta property="og:type" content="website">
<meta name="theme-color" content="#c9a227">
<style>
:root{color-scheme:dark}
body{margin:0;min-height:100vh;display:grid;place-items:center;background:radial-gradient(ellipse at 50% 0%,#2a2350,#0e0c1c 70%);color:#efe6d2;font:16px/1.45 system-ui,-apple-system,Segoe UI,sans-serif}
.card{width:min(420px,92vw);padding:28px;border-radius:28px;background:#1c1833;box-shadow:0 18px 50px #0009,inset 0 2px 0 #fff1;text-align:center}
h1{font-size:20px;margin:0 0 18px;font-weight:700}
img{width:220px;height:220px;border-radius:22px;object-fit:cover;background:#2b2548;display:block;margin:0 auto 16px}
.t{font-size:22px;font-weight:800}.a{opacity:.7;margin-bottom:6px}.s{opacity:.6;font-size:13px;min-height:1.4em}
button.alt{background:#2b2548;color:#efe6d2;display:block;margin:10px auto 0}
button{margin-top:18px;border:0;border-radius:18px;padding:14px 26px;font:700 17px system-ui;background:#e8b93c;color:#231b05;cursor:pointer}
input{width:100%;box-sizing:border-box;border:0;border-radius:14px;padding:11px 14px;background:#2b2548;color:inherit;font:15px system-ui;margin-top:16px}
.how{margin-top:22px;font-size:13px;opacity:.65}
</style></head><body><div class="card">
<h1>$title</h1>
<img id="art" alt="">
<div class="t" id="t">…</div><div class="a" id="a"></div><div class="s" id="s"></div>
<input id="n" placeholder="Your name (so the host sees who's here)" maxlength="32">
<button id="app">Open in Starloom</button>
<button id="go" class="alt">Listen in this browser</button>
<div class="how">Starloom opens and joins by itself. Without it, listen right here in the browser.</div>
<audio id="au" preload="auto"></audio>
</div><script>
const base=location.pathname.replace(/\\/\$/,''),au=document.getElementById('au'),\$=i=>document.getElementById(i);
const gid='web-'+Math.random().toString(36).slice(2,10);let off=0,cur=null,on=false,lastSeek=0;
\$('n').value=localStorage.getItem('slname')||'';
async function clock(){try{const a=Date.now();const j=await (await fetch(base+'/time',{cache:'no-store'})).json();const b=Date.now();off=j.now-(a+b)/2}catch(e){}}
async function tick(){let st;try{const n=encodeURIComponent((\$('n').value||'Browser').slice(0,32));st=await (await fetch(base+'/state?g='+gid+'&n='+n,{cache:'no-store'})).json()}catch(e){\$('s').textContent='Reconnecting…';return}
const s=st.song;\$('s').textContent=(st.listeners||[]).length+' listening'+(s&&!st.playing?' · paused':'');
if(!s){\$('t').textContent=st.host+' isn\\'t playing anything';\$('a').textContent='';if(on)au.pause();return}
\$('t').textContent=s.title;\$('a').textContent=s.artist;
if(s.id!==cur){cur=s.id;\$('art').src=s.art?base+'/art?id='+encodeURIComponent(s.id):'';if(on){au.src=base+'/audio?id='+encodeURIComponent(s.id);lastSeek=0}}
if(!on)return;
const target=(st.posMs+(st.playing?(Date.now()+off-st.at):0))/1000;
if(au.readyState>0&&Math.abs(au.currentTime-target)>1.5&&Date.now()-lastSeek>4000){au.currentTime=target+(st.playing?0.4:0);lastSeek=Date.now()}
if(st.playing&&au.paused)au.play().catch(()=>{});if(!st.playing&&!au.paused)au.pause();}
const applink='starloom://join?u='+encodeURIComponent(location.origin+base);
\$('app').onclick=()=>{localStorage.setItem('slapp','1');location.href=applink};
if(localStorage.getItem('slapp')==='1'){setTimeout(()=>{location.href=applink},300)}
\$('go').onclick=async()=>{localStorage.setItem('slname',\$('n').value);on=!on;\$('go').textContent=on?'Stop listening':'Listen in this browser';
if(on){await clock();cur=null;await tick()}else{au.pause()}};
clock();tick();setInterval(tick,1000);setInterval(clock,30000);
</script></body></html>''';
}

/// STUB: the synced YouTube player page for the app's webview.
String partyYouTubeHtml({required bool host}) => '<!DOCTYPE html><html><body></body></html>';
