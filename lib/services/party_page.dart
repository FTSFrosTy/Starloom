// The party's web pages (see docs/party-v2.md).
//
// [partyPageHtml]: what a browser / Discord's preview sees at the party
// link. [partyYouTubeHtml]: the YouTube player page the app's webview
// loads (`yt?v=…`).

String partyEsc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Shared JS for both pages: a YouTube IFrame player kept in step with the
/// party's `state`. Needs `base` (the party's path) and `off` (host clock
/// minus ours, ms) declared by the page. Uses only YouTube's official
/// embedded player and IFrame Player API; Starloom never touches YouTube's
/// media itself.
///
/// The embed iframe is made by hand (not by the API) so it always carries
/// `referrerpolicy` and an `origin`: YouTube refuses embeds that don't say
/// which site they're on (error 153). If autoplay with sound is blocked, it
/// starts muted and shows a "Tap for sound" button (`#snd`) instead.
///
/// Only errors about the video itself (gone, private, embedding off) are
/// reported to the host, so a player that can't run here doesn't skip it
/// for everyone. The host's own page passes its key (`k` in its URL); the
/// host trusts only that page's reports and falls back to guests' ones.
const String _ytCore = '''
let ytP=null,ytReady=false,ytCur=null,ytErr=null,ytCfg=null,ytSeek=0,ytApi=null,ytPlayed=null,ytShown=null,ytTry=0,ytAutoMuted=false;const ytSent={};
const ytKey=new URLSearchParams(location.search).get('k')||'';
const ytVideoErrors=[2,100,101,150];
function ytLoadApi(){if(ytApi)return ytApi;ytApi=new Promise((r,j)=>{const prev=window.onYouTubeIframeAPIReady;window.onYouTubeIframeAPIReady=()=>{if(prev)prev();r()};const s=document.createElement('script');s.src='https://www.youtube.com/iframe_api';s.async=true;s.onerror=()=>{ytApi=null;j()};document.head.appendChild(s)});return ytApi}
function ytPost(o){if(ytKey)o.k=ytKey;fetch(base+'/ytinfo',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(o)}).catch(()=>{})}
function ytDur(){if(!ytReady||!ytCur||ytErr===ytCur||ytSent[ytCur])return;let d=0;try{d=ytP.getDuration()||0}catch(e){}if(d>0){ytSent[ytCur]=1;ytPost({v:ytCur,durationMs:Math.round(d*1000)})}}
function ytSnd(){const b=document.getElementById('snd');if(b)b.style.display=ytAutoMuted&&ytCur&&ytErr!==ytCur?'block':'none'}
function ytUnmute(){ytAutoMuted=false;ytTry=0;if(ytReady){try{ytP.unMute();ytP.setVolume(100);if(ytCur&&ytErr!==ytCur)ytP.playVideo()}catch(e){}}ytSnd()}
let ytMaking=null;
function ytMake(el,v){if(ytMaking)return ytMaking;ytMaking=ytLoadApi().then(()=>new Promise(r=>{
const box=typeof el==='string'?document.getElementById(el):el;
const f=document.createElement('iframe');
const q=new URLSearchParams({enablejsapi:'1',playsinline:'1',controls:'0',rel:'0',modestbranding:'1',disablekb:'1',fs:'0',iv_load_policy:'3',autoplay:'0',origin:location.origin,widget_referrer:location.origin});
f.src='https://www.youtube.com/embed/'+encodeURIComponent(v||'')+'?'+q.toString();
f.setAttribute('referrerpolicy','strict-origin-when-cross-origin');
f.setAttribute('allow','autoplay; encrypted-media; picture-in-picture');
f.setAttribute('frameborder','0');f.setAttribute('title','YouTube video player');
f.style.cssText='width:100%;height:100%;border:0;display:block';
box.replaceWith(f);f.id=box.id;
ytP=new YT.Player(f,{events:{
onReady:()=>{ytReady=true;r()},
onStateChange:e=>{if(e.data===1){ytPlayed=ytCur;ytTry=0}if(e.data===1||e.data===2||e.data===5)ytShown=ytCur;ytDur();ytSnd();if(window.ytOnChange)window.ytOnChange()},
onError:e=>{const v=ytCur;if(!v)return;const c=Number(e.data);
if(ytVideoErrors.includes(c)){ytErr=v;if(!ytSent[v+'!']){ytSent[v+'!']=1;ytPost({v:v,error:c})}}
else{ytCfg=c;if(!ytSent[v+'?']){ytSent[v+'?']=1;ytPost({v:v,error:c,player:1})}}
ytSnd();if(window.ytOnChange)window.ytOnChange()}}})}));
ytMaking.catch(()=>{ytMaking=null});return ytMaking}
function ytTarget(st){return (st.posMs+(st.playing?(Date.now()+off-st.at):0))/1000}
function ytWant(){if(!ytTry)ytTry=Date.now()}
function ytSync(st,active){if(!ytReady)return;const v=st.song.yt,t=Math.max(0,ytTarget(st));
if(v!==ytCur){ytCur=v;ytErr=null;ytCfg=null;ytPlayed=null;ytShown=null;ytTry=0;ytSeek=Date.now();if(active&&st.playing){ytWant();ytP.loadVideoById({videoId:v,startSeconds:t})}else ytP.cueVideoById({videoId:v,startSeconds:t});ytSnd();return}
if(ytErr===v)return;ytDur();let ps=-1;try{ps=ytP.getPlayerState()}catch(e){}
if(!active){ytTry=0;if(ps===1||ps===3)ytP.pauseVideo();return}
const d=ytP.getDuration()||0;if(ps===0&&d>0&&t>=d-1)return;
if(st.playing){if(ps!==1&&ps!==3){ytWant();ytP.playVideo();
if(Date.now()-ytTry>2500&&!ytAutoMuted){let m=false;try{m=ytP.isMuted()}catch(e){}if(!m){ytAutoMuted=true;try{ytP.mute();ytP.playVideo()}catch(e){}ytSnd()}}}}
else{ytTry=0;if(ps===1||ps===3)ytP.pauseVideo()}
if(ps===1||ps===2){const ct=ytP.getCurrentTime()||0;if(Math.abs(ct-t)>1.5&&Date.now()-ytSeek>4000){ytP.seekTo(t+(st.playing?0.3:0),true);ytSeek=Date.now()}}}
function ytStop(){if(ytReady&&ytCur){try{ytP.stopVideo()}catch(e){}}ytCur=null;ytErr=null;ytCfg=null;ytPlayed=null;ytShown=null;ytTry=0;ytSnd()}
function ytPlayNow(){if(ytReady&&ytCur&&ytErr!==ytCur){try{ytP.unMute();ytP.playVideo()}catch(e){}ytAutoMuted=false;ytSnd()}}
function ytCfgText(){return ytCfg===153||ytCfg===152?'YouTube wouldn’t start the player here (error '+ytCfg+'). Try reloading.':'YouTube couldn’t play this here (error '+ytCfg+').'}
''';

/// [title] and [desc] are already HTML-escaped.
String partyPageHtml({required String title, required String desc}) {
  return '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>$title</title>
<meta property="og:title" content="$title">
<meta property="og:description" content="$desc">
<meta property="og:type" content="website">
<meta name="theme-color" content="#c9a227">
<style>
:root{color-scheme:dark}
*{-webkit-tap-highlight-color:transparent}
body{margin:0;min-height:100vh;background:#0e0c1c radial-gradient(ellipse at 50% 0%,#2a2350,#0e0c1c 70%) no-repeat;color:#efe6d2;font:16px/1.45 system-ui,-apple-system,Segoe UI,sans-serif;padding:max(18px,env(safe-area-inset-top)) 0 max(28px,env(safe-area-inset-bottom))}
.card{width:min(440px,92vw);box-sizing:border-box;margin:0 auto 16px;padding:26px 22px;border-radius:28px;background:#1c1833;box-shadow:0 18px 50px #0009,inset 0 2px 0 #fff1;text-align:center}
h1{font-size:20px;margin:0 0 18px;font-weight:700}
h2{font-size:15px;margin:0 0 12px;font-weight:800;letter-spacing:.04em;text-transform:uppercase;opacity:.75;text-align:left}
img#art{width:220px;height:220px;max-width:100%;border-radius:22px;object-fit:cover;background:#2b2548;display:block;margin:0 auto 16px}
#ytbox{display:none;position:relative;width:100%;aspect-ratio:16/9;border-radius:18px;overflow:hidden;background:#000;margin:0 0 16px;box-shadow:0 10px 30px #0008}
#ytbox iframe,#ytbox>div{width:100%;height:100%;border:0;display:block}
#snd{display:none;position:absolute;left:50%;bottom:12px;transform:translateX(-50%);margin:0;padding:9px 18px;font-size:15px;border-radius:14px;box-shadow:0 6px 18px #000a}
.t{font-size:22px;font-weight:800;overflow-wrap:anywhere}.a{opacity:.7;margin-bottom:6px}.s{opacity:.6;font-size:13px;min-height:1.4em}
.by{font-size:13px;color:#e8b93c;min-height:0}
button.alt{background:#2b2548;color:#efe6d2;display:block;margin:10px auto 0}
button{margin-top:18px;border:0;border-radius:18px;padding:14px 26px;font:700 17px system-ui;background:#e8b93c;color:#231b05;cursor:pointer}
button:disabled{opacity:.5;cursor:default}
input{width:100%;box-sizing:border-box;border:0;border-radius:14px;padding:11px 14px;background:#2b2548;color:inherit;font:16px system-ui;margin-top:16px;outline:none}
input:focus{box-shadow:0 0 0 2px #e8b93c88}
.how{margin-top:22px;font-size:13px;opacity:.65}
.row{display:flex;gap:8px;align-items:center;margin-top:10px}
.row input{margin:0;flex:1;min-width:0}
button.sm{margin:0;padding:10px 16px;font-size:15px;border-radius:14px;flex:none}
.list{text-align:left;margin-top:8px}
.it{display:flex;gap:10px;align-items:center;padding:9px 4px;border-top:1px solid #ffffff10}
.it:first-child{border-top:0}
.it .m{flex:1;min-width:0}
.it .n{font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.it .w{font-size:13px;opacity:.65;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tag{font-size:12px;font-weight:700;padding:3px 9px;border-radius:999px;background:#2b2548;flex:none}
.tag.now{background:#e8b93c;color:#231b05}.tag.wait{background:#4a2f45;color:#f2c6d6}
.msg{font-size:14px;min-height:1.4em;margin-top:8px;text-align:left;opacity:.85}
.msg.bad{color:#f29b9b;opacity:1}
.sep{height:1px;background:#ffffff14;margin:20px 0 16px}
.lbl{font-size:13px;opacity:.65;text-align:left;margin-top:4px}
.bar{height:6px;border-radius:6px;background:#2b2548;overflow:hidden;margin-top:10px;display:none}
.bar>div{height:100%;width:0;background:#e8b93c;transition:width .2s}
.empty{opacity:.55;font-size:14px;padding:6px 4px}
.th{width:64px;height:36px;border-radius:8px;object-fit:cover;flex:none;background:#2b2548}
.gh{font-size:12px;font-weight:800;letter-spacing:.05em;text-transform:uppercase;opacity:.6;margin:14px 0 2px}
#ytn a{color:#e8b93c}
#file{display:none}
</style></head><body><div class="card">
<h1>$title</h1>
<img id="art" alt="">
<div id="ytbox"><div id="ytp"></div><button id="snd" type="button">Tap for sound</button></div>
<div class="t" id="t">…</div><div class="a" id="a"></div><div class="by" id="by"></div><div class="s" id="s"></div>
<input id="n" placeholder="Your name (so the host sees who's here)" maxlength="32" autocomplete="nickname">
<button id="app">Open in Starloom</button>
<button id="go" class="alt">Listen in this browser</button>
<div class="how">Starloom opens and joins by itself. Without it, listen right here in the browser.</div>
<audio id="au" preload="auto"></audio>
</div>
<div class="card">
<h2>Add a song or YouTube video</h2>
<button id="ytgo" style="width:100%;margin:0 0 10px;background:#c4302b;color:#fff">▶ Add a YouTube video</button>
<input id="q" type="search" placeholder="Song name, or paste a YouTube link" autocomplete="off" enterkeyhint="search" style="margin-top:0">
<div class="lbl" style="margin-top:8px">Search the host’s music and YouTube, or paste a link from YouTube.</div>
<div class="list" id="res"></div>
<button class="alt" id="yts" style="display:none;width:100%"></button>
<div class="list" id="ytr"></div>
<div class="msg" id="ytn"></div>
<div class="sep"></div>
<button class="alt" id="up" style="margin-top:0;width:100%">Send a song from this device</button>
<input id="file" type="file" accept="audio/*,.mp3,.m4a,.aac,.flac,.wav,.ogg,.opus,.alac,.aiff,.aif">
<div class="bar" id="bar"><div id="barf"></div></div>
<div class="msg" id="rmsg"></div>
</div>
<div class="card">
<h2>Up next</h2>
<div class="list" id="ql"><div class="empty">Nothing requested yet.</div></div>
</div>
<script>
const base=location.pathname.replace(/\\/\$/,''),au=document.getElementById('au'),\$=i=>document.getElementById(i);
const gid='web-'+Math.random().toString(36).slice(2,10);let off=0,cur=null,on=false,lastSeek=0,last=null;
$_ytCore
\$('n').value=localStorage.getItem('slname')||'';
\$('n').onchange=()=>localStorage.setItem('slname',\$('n').value);
function who(){return (\$('n').value.trim()||('Guest '+gid.slice(4,8))).slice(0,32)}
async function clock(){try{const a=Date.now();const j=await (await fetch(base+'/time',{cache:'no-store'})).json();const b=Date.now();off=j.now-(a+b)/2}catch(e){}}
function showYt(y){\$('ytbox').style.display=y?'block':'none';\$('art').style.display=y?'none':'block'}
function ytHint(){const st=last;if(!st||!st.song||!st.song.yt)return;if(ytErr===st.song.yt){\$('s').textContent='This video’s owner only lets it play on YouTube itself, so it’s skipped. Try a lyrics or audio upload instead.';return}if(ytCfg&&ytCur===st.song.yt){\$('s').textContent=ytCfgText();return}}
\$('snd').onclick=ytUnmute;
window.ytOnChange=ytHint;
let fails=0,gone=0,ended=false,lastT=-1,stuck=0,ticker=0,qTicker=0;
function endParty(t){if(ended)return;ended=true;on=false;clearInterval(ticker);clearInterval(qTicker);au.pause();au.removeAttribute('src');try{ytStop()}catch(e){}showYt(false);
\$('t').textContent=t;\$('a').textContent='Thanks for listening.';\$('by').textContent='';\$('s').textContent='';\$('app').style.display='none';\$('go').style.display='none';\$('n').style.display='none';document.querySelectorAll('.card')[1].style.display='none';document.querySelectorAll('.card')[2].style.display='none'}
function audioUrl(id){return base+'/audio?id='+encodeURIComponent(id)}
function reloadAudio(){if(!on||!cur)return;au.src=audioUrl(cur)+'&r='+Date.now();lastSeek=0;stuck=0;au.play().catch(()=>{})}
au.onerror=()=>{if(on&&cur&&last&&last.song&&!last.song.yt)setTimeout(reloadAudio,1500)};
async function tick(){if(ended)return;let st,r;try{const n=encodeURIComponent(who());r=await fetch(base+'/state?g='+gid+'&n='+n+(on?'&l=1':''),{cache:'no-store'});st=await r.json()}catch(e){fails++;gone=(r&&(r.status===404||r.status===410))?gone+1:0;
if(gone>=3){endParty('The party has ended');return}\$('s').textContent=fails>2?'Reconnecting…':\$('s').textContent;return}
fails=0;gone=0;if(st.ended){endParty((st.host||'The host')+' ended the party');return}
last=st;const s=st.song;\$('s').textContent=(st.listeners||[]).length+' listening'+(s&&!st.playing?' · paused':'');
if(!s){\$('t').textContent=st.host+' isn’t playing anything';\$('a').textContent='';\$('by').textContent='';showYt(false);ytStop();if(on)au.pause();return}
\$('t').textContent=s.title;\$('a').textContent=s.artist;\$('by').textContent=s.by?'asked for by '+s.by:'';
if(s.yt){
if(cur!==s.id){cur=s.id;\$('art').removeAttribute('src')}
if(!au.paused)au.pause();if(au.getAttribute('src')){au.removeAttribute('src');au.load()}
showYt(true);if(!ytReady){ytMake('ytp',s.yt).catch(()=>{});return}
ytSync(st,on);ytHint();
if(on&&st.playing&&ytErr!==s.yt&&ytPlayed!==s.yt){let ps=-1;try{ps=ytP.getPlayerState()}catch(e){}if(ps===-1||ps===5)\$('s').textContent='Tap the video if it doesn’t start'}
return}
showYt(false);ytStop();
if(s.id!==cur){cur=s.id;stuck=0;lastT=-1;if(s.art)\$('art').src=base+'/art?id='+encodeURIComponent(s.id);else \$('art').removeAttribute('src');if(on){au.src=audioUrl(s.id);lastSeek=0}}
if(!on)return;
const target=(st.posMs+(st.playing?(Date.now()+off-st.at):0))/1000;
// Should be playing but stuck (a network blip): load the song again.
const dur=(s.durationMs||0)/1000;if(st.playing&&!(dur>0&&target>dur-3)){if(au.currentTime===lastT||au.paused)stuck++;else stuck=0}else stuck=0;lastT=au.currentTime;
if(stuck>=8){reloadAudio();return}
if(au.readyState>0&&Math.abs(au.currentTime-target)>1.5&&Date.now()-lastSeek>4000){au.currentTime=target+(st.playing?0.4:0);lastSeek=Date.now()}
if(st.playing&&au.paused)au.play().catch(()=>{});if(!st.playing&&!au.paused)au.pause();}
const applink='starloom://join?u='+encodeURIComponent(location.origin+base);
// Remember "has the app" only once the app really opened (this page went
// to the background), so a phone without Starloom isn't sent there again.
function openApp(){const t=Date.now();const h=()=>{if(document.hidden&&Date.now()-t<4000){try{localStorage.setItem('slapp','1')}catch(e){}}};document.addEventListener('visibilitychange',h,{once:true});location.href=applink}
\$('app').onclick=openApp;
let auto=null;try{auto=localStorage.getItem('slapp')}catch(e){}
if(auto==='1'&&!/[?&]web=1/.test(location.search)){setTimeout(()=>{location.href=applink},300);\$('go').textContent='Listen in this browser instead'}
\$('go').onclick=async()=>{localStorage.setItem('slname',\$('n').value);on=!on;\$('go').textContent=on?'Stop listening':'Listen in this browser';
if(on){if(last&&last.song&&last.song.yt&&last.playing)ytPlayNow();au.play().catch(()=>{});await clock();cur=null;await tick()}else{au.pause();if(ytReady&&ytCur){try{ytP.pauseVideo()}catch(e){}}}};
clock();tick();ticker=setInterval(tick,1000);setInterval(clock,30000);

function msg(t,bad){const m=\$('rmsg');m.textContent=t||'';m.className=bad?'msg bad':'msg'}
function done(j){if(j&&j.ok){msg(j.note?j.note+(j.pending?' Waiting for the host to OK it.':''):(j.pending?'Sent! Waiting for the host to OK it.':'Added to the queue.'));loadQueue();return true}msg((j&&j.error)||'That didn’t work.',true);return false}
async function post(path,body){const r=await fetch(base+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});try{return await r.json()}catch(e){return {ok:false,error:'The host didn’t answer ('+r.status+').'}}}
function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e}
function fmt(ms){if(!ms)return '';const s=Math.round(ms/1000);return Math.floor(s/60)+':'+String(s%60).padStart(2,'0')}

let qSeq=0,qTimer=0,ytSeq=0;
const ytLink=/(?:youtube\\.com\\/(?:watch\\?(?:[^#\\s]*&)?v=|embed\\/|shorts\\/|live\\/|v\\/)|youtu\\.be\\/)([A-Za-z0-9_-]{11})/;
\$('q').oninput=()=>{clearTimeout(qTimer);qTimer=setTimeout(search,300)};
\$('ytgo').onclick=async()=>{const q=\$('q');const t=q.value.trim();
if(t){if(/youtu\\.?be/i.test(t))search(true);else ytSearch(t);return}
try{const c=((await navigator.clipboard.readText())||'').trim();if(/youtu\\.?be/i.test(c)){q.value=c;search(true);return}}catch(e){}
q.placeholder='Type a song to search YouTube, or paste a YouTube link';q.focus()};
\$('q').onkeydown=e=>{if(e.key==='Enter'){clearTimeout(qTimer);search(true);\$('q').blur()}};
function addBtn(label,body,okText){const b=el('button','sm',label);b.onclick=async()=>{b.disabled=true;b.textContent='…';let j2;try{j2=await post('/request',Object.assign({by:who()},body))}catch(e){j2={ok:false,error:'Couldn’t reach the host.'}}
if(done(j2)){b.textContent=j2.pending?'Asked':okText}else{b.disabled=false;b.textContent=label}};return b}
function ytRow(v){const it=el('div','it'),m=el('div','m');const im=el('img','th');im.loading='lazy';im.alt='';im.src=v.thumb;m.append(el('div','n',v.title),el('div','w',[v.channel,fmt(v.durationMs)].filter(Boolean).join(' · ')));
it.append(im,m,addBtn('Add',{kind:'youtube',url:'https://www.youtube.com/watch?v='+v.id},'Added'));return it}
function ytNote(text,link){const n=\$('ytn');n.className='msg';n.replaceChildren(text);if(link){n.append(' ');const a=el('a',null,'Find it on YouTube ↗');a.href=link;a.target='_blank';a.rel='noopener noreferrer';n.append(a,'. Copy the video’s link, then paste it in the box above.')}}
async function search(enter){const q=\$('q').value.trim(),seq=++qSeq,box=\$('res');\$('ytr').replaceChildren();ytNote('');
const yts=\$('yts');
if(!q){box.replaceChildren();yts.style.display='none';return}
const m=q.match(ytLink);
if(m){yts.style.display='none';const it=el('div','it'),mm=el('div','m');const im=el('img','th');im.alt='';im.src='https://i.ytimg.com/vi/'+m[1]+'/mqdefault.jpg';mm.append(el('div','n','YouTube video'),el('div','w','From the link you pasted'));
it.append(im,mm,addBtn('Add',{kind:'youtube',url:q},'Added'));box.replaceChildren(el('div','gh','YouTube link'),it);return}
yts.textContent='Search YouTube for “'+q+'”';yts.style.display='block';yts.onclick=()=>ytSearch(q);
let j;try{j=await (await fetch(base+'/search?q='+encodeURIComponent(q),{cache:'no-store'})).json()}catch(e){if(seq===qSeq)box.replaceChildren(el('div','empty','Couldn’t search right now.'));return}
if(seq!==qSeq)return;const rs=(j&&j.results)||[];
const head=el('div','gh','The host’s music');
if(!rs.length){box.replaceChildren(head,el('div','empty','No songs match. Try YouTube below.'))}
else box.replaceChildren(head,...rs.map(r=>{const it=el('div','it'),mm=el('div','m');mm.append(el('div','n',r.title),el('div','w',[r.artist,r.album,fmt(r.durationMs)].filter(Boolean).join(' · ')));
it.append(mm,addBtn('Request',{kind:'song',id:r.id},'Added'));return it}));
if(enter&&!rs.length)ytSearch(q)}
async function ytSearch(q){const seq=++ytSeq,box=\$('ytr'),b=\$('yts');b.disabled=true;b.textContent='Searching YouTube…';ytNote('');
let j;try{j=await (await fetch(base+'/ytsearch?q='+encodeURIComponent(q),{cache:'no-store'})).json()}catch(e){j=null}
if(seq!==ytSeq)return;b.disabled=false;b.style.display='none';
const page='https://www.youtube.com/results?search_query='+encodeURIComponent(q);
if(!j){ytNote('Couldn’t search YouTube.',page);return}
if(j.needKey){ytNote('YouTube search isn’t turned on at the host.',page);return}
if(j.error){ytNote(j.error,page);return}
const rs=j.results||[];if(!rs.length){ytNote('Nothing on YouTube matches that.',page);return}
box.replaceChildren(el('div','gh','YouTube'),...rs.map(ytRow))}

const exts=['mp3','m4a','aac','flac','wav','ogg','opus','alac','aiff','aif'];
\$('up').onclick=()=>\$('file').click();
\$('file').onchange=()=>{const f=\$('file').files[0];\$('file').value='';if(!f)return;
const ext=(f.name.split('.').pop()||'').toLowerCase();if(!exts.includes(ext)){msg('That isn’t a song file Starloom can play.',true);return}
if(f.size>80*1024*1024){msg('That file is too big (80 MB max).',true);return}
let name=f.name.replace(/\\.[^.]+\$/,''),artist='',title=name;const dash=name.indexOf(' - ');if(dash>0){artist=name.slice(0,dash).trim();title=name.slice(dash+3).trim()}
const url=base+'/upload?by='+encodeURIComponent(who())+'&title='+encodeURIComponent(title)+'&artist='+encodeURIComponent(artist)+'&name='+encodeURIComponent(f.name);
const x=new XMLHttpRequest();x.open('POST',url);\$('up').disabled=true;\$('bar').style.display='block';\$('barf').style.width='0';msg('Sending “'+title+'”…');
x.upload.onprogress=e=>{if(e.lengthComputable){const p=Math.round(e.loaded*100/e.total);\$('barf').style.width=p+'%';msg('Sending “'+title+'”… '+p+'%')}};
const end=()=>{\$('up').disabled=false;\$('bar').style.display='none'};
x.onload=()=>{end();let j;try{j=JSON.parse(x.responseText)}catch(e){j={ok:false,error:'The host didn’t answer ('+x.status+').'}}done(j)};
x.onerror=()=>{end();msg('The upload failed. Check your connection and try again.',true)};
x.send(f)};

async function loadQueue(){let j;try{j=await (await fetch(base+'/queue',{cache:'no-store'})).json()}catch(e){return}
const items=((j&&j.items)||[]).filter(i=>i.status==='pending'||i.status==='queued'||i.status==='playing');
items.sort((a,b)=>(b.status==='playing')-(a.status==='playing'));const box=\$('ql');
if(!items.length){box.replaceChildren(el('div','empty',j&&j.autoAccept===false?'Nothing requested yet. The host OKs each request.':'Nothing requested yet.'));return}
box.replaceChildren(...items.map(i=>{const it=el('div','it'),m=el('div','m');
const kind=i.kind==='youtube'?'YouTube':(i.kind==='upload'?'their own song':'');
m.append(el('div','n',i.title),el('div','w',[i.artist,kind,'asked by '+i.by].filter(Boolean).join(' · ')));it.append(m);
if(i.status==='playing')it.append(el('span','tag now','Playing'));else if(i.status==='pending')it.append(el('span','tag wait','waiting for the host'));
return it}))}
loadQueue();qTicker=setInterval(()=>{if(!document.hidden)loadQueue()},3000);
</script></body></html>''';
}

/// The synced YouTube player page for the app's webview: just the video,
/// fitted 16:9 into a black window, following the party's `state`.
String partyYouTubeHtml({required bool host}) {
  return '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Starloom · YouTube</title>
<style>
html,body{margin:0;height:100%;background:#000;overflow:hidden;color:#efe6d2;font:14px/1.4 system-ui,-apple-system,Segoe UI,sans-serif}
#wrap{position:fixed;left:50%;top:50%;transform:translate(-50%,-50%);width:min(100vw,177.778vh);height:min(100vh,56.25vw);visibility:hidden}
#wrap iframe,#wrap>div{width:100%;height:100%;border:0;display:block}
#msg{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;text-align:center;padding:12px;opacity:.75;pointer-events:none}
#snd{display:none;position:fixed;left:50%;bottom:10px;transform:translateX(-50%);border:0;border-radius:12px;padding:8px 16px;font:700 14px system-ui;background:#e8b93c;color:#231b05;box-shadow:0 6px 18px #000a;cursor:pointer}
</style></head><body>
<div id="wrap"><div id="ytp"></div></div>
<div id="msg">Starting…</div>
<button id="snd" type="button">Tap for sound</button>
<script>
const base=location.pathname.replace(/\\/yt\\/?\$/,'');let off=0;
$_ytCore
const wrap=document.getElementById('wrap'),msgEl=document.getElementById('msg');
function show(v,m){wrap.style.visibility=v?'visible':'hidden';msgEl.textContent=m||'';msgEl.style.display=m?'flex':'none'}
let last=null;
function paint(){const s=last&&last.song;if(!s||!s.yt){show(false,'');return}
if(ytErr===s.yt){show(false,'This video’s owner only lets it play on YouTube itself, so it’s skipped. Try a lyrics or audio upload instead.');return}
if(ytCfg&&ytCur===s.yt&&ytShown!==s.yt){show(false,ytCfgText());return}
if(ytShown===s.yt){show(true,'');return}
show(false,'Starting…')}
window.ytOnChange=paint;
document.getElementById('snd').onclick=ytUnmute;
async function clock(){try{const a=Date.now();const j=await (await fetch(base+'/time',{cache:'no-store'})).json();const b=Date.now();off=j.now-(a+b)/2}catch(e){}}
async function tick(){let st;try{st=await (await fetch(base+'/state',{cache:'no-store'})).json()}catch(e){return}
last=st;const s=st.song;
if(!s||!s.yt){ytStop();paint();return}
if(!ytReady){paint();ytMake('ytp',s.yt).then(()=>tick(),()=>{});return}
ytSync(st,true);paint()}
clock().then(tick);setInterval(tick,1000);setInterval(clock,30000);
</script></body></html>''';
}

/// What the party link shows for a few seconds after the host ends it.
/// [host] is already HTML-escaped.
String partyEndedHtml(String host) => '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$host's party has ended</title>
<meta property="og:title" content="$host's Starloom party has ended">
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0e0c1c;color:#efe6d2;font:17px/1.45 system-ui,-apple-system,Segoe UI,sans-serif;text-align:center;padding:24px;box-sizing:border-box}</style>
</head><body><div><h1 style="font-size:22px">$host's party has ended</h1><p style="opacity:.7">Thanks for listening.</p></div></body></html>''';
