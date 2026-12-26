(function(){
const {useState,useEffect}=React;
const html=htm.bind(React.createElement);
/* the few line icons this page uses, drawn here so it doesn't download an icon library */
const PATHS={ArrowRight:'M5 12h14M13 6l6 6-6 6',Play:'M7 4.5v15l12-7.5z',Menu:'M4 7h16M4 12h16M4 17h16',X:'M6 6l12 12M18 6L6 18',
  Check:'M5 12.5l4.5 4.5L19 7.5',Eye:'M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6',
  Swap:'M4 8h13M13.5 4.5L17 8l-3.5 3.5M20 16H7M10.5 12.5L7 16l3.5 3.5',Up:'M3.5 18.5L9 12.8l3.4 3L20 7.5M15 7.5h5v5',
  Trade:'M7 20V6M3.5 9.5L7 6l3.5 3.5M17 4v14M13.5 14.5L17 18l3.5-3.5',Tv:'M3 5h18v12H3zM9 20.5h6M12 17v3.5',Board:'M4 6h16M4 12h11M4 18h6'};
const Ico=(name,{size=16,color='currentColor'}={})=>html`<svg width=${size} height=${size} viewBox="0 0 24 24" fill="none" stroke=${color} strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d=${PATHS[name]}/></svg>`;
const APP_URL='/?auth=login';
const OPEN_APP_URL='/';           // signed in: a bare visit goes straight to the app
const SIGNUP_URL='/?auth=signup';   // the "free" buttons are for new people: open Sign up, not Sign in
const SAMPLE_URL='/?sample=1';       // the real screens on a made-up league, no account (sample.js)
const fmt=n=>Number(n).toFixed(1);
/* where a visitor came from: ?src= or utm_source on the first visit, kept for sign-up (app.js sends it; the server checks it) */
/* no tag: the linking site as "ref-<host>" (same rule as app.js referrerSource) */
function referrerSource(ref,ownHost){try{const bare=h=>String(h||'').toLowerCase().replace(/^(www|m)\./,'');const host=bare(new URL(ref).hostname);
  if(!host||host===bare(ownHost)||host==='accounts.google.com')return'';const v=('ref-'+host.replace(/[^a-z0-9]+/g,'-')).slice(0,40).replace(/-+$/,'');
  return /^[a-z0-9_-]{1,40}$/.test(v)?v:''}catch(e){return''}}
try{const q=new URLSearchParams(window.location.search);const v=(q.get('src')||q.get('utm_source')||'').trim().toLowerCase()||referrerSource(document.referrer,window.location.hostname);
  if(/^[a-z0-9_-]{1,40}$/.test(v)&&!localStorage.getItem('ll_signup_src'))localStorage.setItem('ll_signup_src',v)}catch(e){}
/* ---------- logo ---------- */
function Logo({size=40}){   // the real Lineup Lab app icon (same file as the app, the favicon and the Daily Drive bar)
  return html`<img src=${size>64?'/icons/icon-512.png':'/icons/icon-192.png'} width=${size} height=${size} alt="Lineup Lab logo"
    style=${{display:'block',width:size,height:size,borderRadius:Math.round(size*.24),boxShadow:'0 0 0 1px rgba(124,242,166,.25),0 8px 24px -10px rgba(0,0,0,.8)'}}/>`;
}


/* ---------- NAV ---------- */
/* One label per place, here and everywhere else: Sign in, Sign up free, Sample league, Open app, Play today. */
function Nav({user}){
  const links=[['Home','#top'],['The Daily Drive','/play'],['Sample league',SAMPLE_URL],['Fantasy tools','#tools'],['Pricing','#pricing']];
  const [open,setOpen]=useState(false);
  const row="block px-4 py-3 rounded-xl text-[15px] font-semibold no-underline text-white hover:bg-white/5";
  return html`<header className="sticky top-0 z-50 gutter" style=${{top:'env(safe-area-inset-top,0px)'}}>
    <div className="wrap pt-3">
      <nav className="glass rounded-2xl flex items-center justify-between px-3 sm:px-4 py-2.5" aria-label="Main">
        <a href="#top" className="flex items-center gap-2.5 no-underline text-white">
          <${Logo} size=${34}/><span className="font-extrabold tracking-tight text-[16px] sm:text-[17px] whitespace-nowrap">Lineup Lab</span>
        </a>
        <div className="hidden md:flex items-center gap-1">
          ${links.map(([t,h])=>html`<a key=${h} href=${h} className="px-3.5 py-2 rounded-full text-[14px] font-semibold text-[#B6CBBF] hover:text-white hover:bg-white/5 no-underline transition-colors">${t}</a>`)}
        </div>
        <div className="flex items-center gap-2">
          ${user?html`<a className="btn btn-mint btn-sm no-underline" href=${OPEN_APP_URL}>Open app</a>`:html`
            <a className="btn btn-ghost btn-sm no-underline" href=${APP_URL}>Sign in</a>
            <a className="nav-wide btn btn-mint btn-sm no-underline" href=${SIGNUP_URL}>Sign up free</a>`}
          <button className="md:hidden btn btn-ghost btn-sm" aria-label=${open?'Close menu':'Open menu'} aria-expanded=${open} onClick=${()=>setOpen(o=>!o)}>${Ico(open?'X':'Menu')}</button>
        </div>
      </nav>
      ${open&&html`<div className="glass rounded-2xl mt-2 p-2 md:hidden" onClick=${()=>setOpen(false)}>
        ${links.map(([t,h])=>html`<a key=${h} href=${h} className=${row}>${t}</a>`)}
      </div>`}
    </div>
  </header>`;
}

/* ---------- HERO ---------- */
const TOOLS=[['Swap','Start/Sit','Who to play this week, with the matchup and weather behind it'],
  ['Up','Waivers','Free agents weighed against the players on your bench'],
  ['Trade','Trades','How an offer changes both starting lineups'],
  ['Tv','Live scores','Your players’ points while the games are on'],
  ['Board','Big Board','Every position on one rest-of-season list']];
function BrandHero({user}){
  return html`<section id="top" className="gutter hero-pad">
    <div className="wrap lab-hero">
      <div className="lab-brand rise"><${Logo} size=${48}/><b>Lineup Lab</b></div>
      <h1 className="lab-h1" aria-label="Set the lineup that wins.">
        <span className="kinetic" aria-hidden="true"><span className="up">Set the lineup</span></span><br/>
        <span className="kinetic" aria-hidden="true"><span className="up up2 hl">that wins.</span></span>
      </h1>
      <p className="lab-lede rise">Who to start, who to pick up and which trades help, worked out for your own fantasy roster. Free for Sleeper and ESPN leagues.</p>
      <div className="lab-cta rise" data-signed-in=${user?'1':'0'}>
        ${user?html`
          <a className="btn btn-mint no-underline" href=${OPEN_APP_URL}>Open app ${Ico('ArrowRight')}</a>
          <a className="btn btn-ghost no-underline" href="/play">${Ico('Play')}Play today</a>`:html`
          <a className="btn btn-mint no-underline" href=${SIGNUP_URL}>Sign up free ${Ico('ArrowRight')}</a>
          <a className="btn btn-ghost no-underline" href=${SAMPLE_URL}>${Ico('Eye')}See a sample league</a>`}
      </div>
      ${!user&&html`<p className="lab-note rise">No account needed for the sample.</p>`}
    </div>
  </section>`;
}

/* ---------- THE SAMPLE LEAGUE, FOR REAL ---------- */
/* Nothing in this section is typed in: it is this week's sample lineup and the engine's own call on it, from
   /api/sample/preview. When that can't be loaded the section says what the sample is and shows no numbers. */
function Face({p,size=34}){
  const [bad,setBad]=useState(false);
  const initials=String(p.name||'').split(' ').map(x=>x[0]).slice(0,2).join('');
  return html`<span className="face" style=${{width:size,height:size}} aria-hidden="true"><b>${initials}</b>${p.headshot_url&&!bad&&html`<img src=${'/api/img?url='+encodeURIComponent(p.headshot_url)} alt="" loading="lazy" onError=${()=>setBad(true)}/>`}</span>`;
}
/* the opponent, colored by how it defends this position: the engine's own soft/average/tough tag */
const versus=p=>p.opponent?html`${p.home?'vs ':'at '}<b className=${'opp '+(p.matchup_tag||'')} title=${p.matchup_tag?p.matchup_tag+' matchup':undefined}>${p.opponent}</b>`:'';
function Call({call}){
  const side=(p,on)=>html`<div className=${'call-side'+(on?' on':'')}>
    <span className="call-tag">${on?'Start':'Sit'}</span><${Face} p=${p} size=${56}/>
    <b>${p.name} <i>${p.team}</i></b><span className="call-vs">${p.position} ${versus(p)}</span>
    ${p.proj!=null&&html`<span className="call-num">${fmt(p.proj)}<i>proj</i></span>`}</div>`;
  return html`<div className="call">${side(call.start,true)}${side(call.sit,false)}</div>`;
}
function Sample(){
  const [d,setD]=useState(undefined);
  useEffect(()=>{let live=true;
    fetch('/api/sample/preview').then(r=>r.ok?r.json():null).catch(()=>null).then(j=>{if(live)setD(j&&j.starters&&j.starters.length?j:null)});
    return()=>{live=false}},[]);
  const call=d&&d.call, over=d&&d.season_over;
  const gain=call&&call.kind==='change'&&call.start.proj!=null&&call.sit.proj!=null?call.start.proj-call.sit.proj:0;   // this one swap, not the whole lineup
  return html`<section id="sample" className="gutter band"><div className="wrap">
    <div className="card smp-card">
      <div className="smp-copy">
        <span className="eyebrow">Sample league${d?' · week '+d.week:''}</span>
        <h2>${call?(call.kind==='change'?'This lineup has a better start on the bench.':'This lineup has a close call.'):'See the app before you sign up.'}</h2>
        <p>${call?html`${call.kind==='change'?'Our engine would play ':'Our engine leans '}<b>${call.start.name}</b> over <b>${call.sit.name}</b>${gain>=0.1?html`, worth <b>${fmt(gain)} projected points</b>`:''}.`:over?'The season is over, so the sample shows the final week’s real results.':'My Team, Start/Sit and Waivers, running on a sample roster of real NFL players.'}</p>
        <p className="smp-fine">Real players, projections and advice. The teams are made up.</p>
        <a className="btn btn-mint no-underline" href=${SAMPLE_URL}>See a sample league ${Ico('ArrowRight')}</a>
      </div>
      <div className="smp-live" aria-busy=${d===undefined}>
        ${d===undefined?html`<div className="smp-wait"><i></i><i></i><i></i><i></i><i></i></div>`:d===null?html`<ul className="smp-what">${TOOLS.slice(0,2).map(t=>html`<li key=${t[1]}>${Ico(t[0],{size:20,color:'#7CF2A6'})}<div><b>${t[1]}</b><span>${t[2]}</span></div></li>`)}</ul>`:html`
          ${call&&html`<${Call} call=${call}/>`}
          <ul className="smp-rows">${d.starters.map((p,i)=>html`<li key=${i}><em>${p.slot}</em><${Face} p=${p}/><span className="smp-n">${p.name} <i>${p.team}</i></span><span className="smp-v">${versus(p)}</span><b>${p.proj!=null?fmt(p.proj):'—'}</b></li>`)}</ul>
          <div className="smp-key">${over?'Points scored':'Projected points, full PPR'}</div>`}
      </div>
    </div>
  </div></section>`;
}

/* ---------- THE TWO DOORS ---------- */
function Doors({user}){
  return html`<section id="tools" className="gutter"><div className="wrap lab-doors">
    <div className="card door">
      <div className="door-top"><span className="eyebrow">For your league</span><span className="tag">Sleeper · ESPN</span></div>
      <h2>Fantasy tools</h2>
      <p>Connect your Sleeper or ESPN league and every screen works from your own roster and scoring.</p>
      <div className="door-list">${TOOLS.map(c=>html`<div className="door-li" key=${c[1]}><span className="ic">${Ico(c[0],{color:'#7CF2A6'})}</span><div><b>${c[1]}</b><span>${c[2]}</span></div></div>`)}</div>
      <p className="door-fine">We only read your league. Nothing gets posted or changed. ESPN is in beta: public leagues connect with a link, private ones need your ESPN cookies.</p>
      <div className="door-cta">${user?html`<a className="btn btn-mint no-underline" href=${OPEN_APP_URL}>Open app ${Ico('ArrowRight')}</a>`
        :html`<a className="btn btn-mint no-underline" href=${SIGNUP_URL}>Sign up free ${Ico('ArrowRight')}</a>`}</div>
    </div>
    <div className="card door door-drive">
      <a className="door-cover" href="/play" aria-label="Play The Daily Drive">
        <img src="/img/daily-drive-cover.webp" alt="The Daily Drive: a pixel-art night game on a football field" width="627" height="552" loading="lazy"/>
      </a>
      <div className="door-top"><span className="eyebrow">Every day · free</span></div>
      <h2>The Daily Drive</h2>
      <p>Seven NFL trivia plays a day. The rarer your answer, the bigger the play. No account needed.</p>
      <div className="door-cta"><a className="btn btn-ghost no-underline" href="/play">${Ico('Play',{size:16})}Play today</a></div>
    </div>
  </div></section>`;
}

/* ---------- PRICING ---------- */
/* League sync is free and unlimited. Pro is a waitlist only: no price, nothing in it built yet. Its waitlist reuses the
   server's existing "manager" plan id (server.py _WAITLIST_PLANS), so the stored sign-ups keep working. */
const PRO_PLAN='manager';
const PRO_FEATURES=['Deeper player cards with the full "what moved it" breakdown','A deeper trade analyzer','A draft kit for next season','Daily Drive extras'];
function Waitlist({plan,label}){
  const [email,setEmail]=useState('');const [st,setSt]=useState('idle');const [msg,setMsg]=useState('');
  const submit=async e=>{e.preventDefault();
    if(!/^\S+@\S+\.\S+$/.test(email)){setSt('err');setMsg('Enter an email like you@school.edu.');return}
    setSt('busy');setMsg('');
    try{const r=await fetch('/api/waitlist',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:email.trim(),plan})});
      if(!r.ok){const d=await r.json().catch(()=>({}));throw new Error(d.detail||'Something went wrong. Try again in a minute.')}
      (window.heycatchCalls=window.heycatchCalls||[]).push(['trackEvent','waitlist_joined',{plan}]);   // heycatch.js sends it; no email in it
      setSt('done')}catch(x){setSt('err');setMsg(x.message)}};
  if(st==='done')return html`<div className="text-[14px] font-semibold mint" role="status">You are on the list. We will email you when ${label} opens.</div>`;
  return html`<form onSubmit=${submit} noValidate className="grid gap-2.5">
    <label className="sr-only" htmlFor=${'wl-'+plan}>Email for the ${label} waitlist</label>
    <input id=${'wl-'+plan} className="field" type="email" placeholder="you@email.com" value=${email} onChange=${e=>setEmail(e.target.value)} autoComplete="email"/>
    <button type="submit" className="btn btn-ghost w-full" disabled=${st==='busy'}>${st==='busy'?'Saving…':'Join the waitlist'}</button>
    ${st==='err'&&html`<div className="text-[13px]" style=${{color:'var(--bad)'}} role="alert">${msg}</div>`}
  </form>`;
}
function Pricing({user}){
  return html`<section id="pricing" className="gutter band"><div className="wrap">
    <h2 className="sec-h">Every league, free. <span className="hl">Pro is coming soon.</span></h2>
    <div className="plans">
      <div className="card p-6 sm:p-7 h-full flex flex-col">
        <div className="font-extrabold text-[20px]">Free</div>
        <div className="plan-0">$0</div>
        <div className="font-bold text-[15px]">Sync every league you play in</div>
        <p className="muted text-[14px] mt-3 mb-6">Start/Sit, waivers, trades, live scores and the Big Board for every league you connect. No card needed.</p>
        <div className="mt-auto">${user?html`<a className="btn btn-mint w-full no-underline" href=${OPEN_APP_URL}>Open app</a>`:html`<a className="btn btn-mint w-full no-underline" href=${SIGNUP_URL}>Sign up free ${Ico('ArrowRight')}</a>`}</div>
      </div>
      <div className="card p-6 sm:p-7 h-full flex flex-col">
        <div className="flex items-center justify-between mb-5"><div className="font-extrabold text-[20px]">Pro</div><span className="tag">Coming soon</span></div>
        <div className="font-bold text-[15px]">Planned for Pro, not built yet:</div>
        <ul className="grid gap-2 mt-3 mb-6">${PRO_FEATURES.map(f=>html`<li key=${f} className="pro-li muted">${Ico('Check',{color:'#7CF2A6'})}<span>${f}</span></li>`)}</ul>
        <div className="mt-auto"><${Waitlist} plan=${PRO_PLAN} label="Pro"/></div>
      </div>
    </div>
  </div></section>`;
}

/* ---------- CLOSE + FOOTER ---------- */
function Final({user}){
  return html`<section className="gutter final-pad"><div className="wrap final">
    <h2 className="sec-h">Your league. <span className="hl">Your week, decided.</span></h2>
    <p>${user?'Your screens are one tap away.':'Make an account, type your name on Sleeper or paste your ESPN league link, and pick your team.'}</p>
    <div className="lab-cta">${user?html`<a className="btn btn-mint no-underline" href=${OPEN_APP_URL}>Open app ${Ico('ArrowRight')}</a>`:html`
      <a className="btn btn-mint no-underline" href=${SIGNUP_URL}>Sign up free ${Ico('ArrowRight')}</a>
      <a className="btn btn-ghost no-underline" href=${SAMPLE_URL}>${Ico('Eye')}See a sample league</a>`}</div>
  </div></section>`;
}
function Footer({user}){
  const a="muted no-underline hover:text-white foot-a";
  return html`<footer className="gutter pb-12"><div className="wrap pt-8 flex flex-wrap items-center justify-between gap-4" style=${{borderTop:'1px solid rgba(255,255,255,.07)'}}>
    <div className="flex items-center gap-2.5"><${Logo} size=${28}/><span className="font-extrabold">Lineup Lab</span></div>
    <div className="text-[12.5px] muted">An independent fantasy football tool. Not affiliated with the NFL, Sleeper or ESPN.</div>
    <div className="flex flex-wrap gap-5 text-[13px]"><a className=${a} href="/play">The Daily Drive</a><a className=${a} href=${SAMPLE_URL}>Sample league</a><a className=${a} href="/legal/terms">Terms</a><a className=${a} href="/legal/privacy">Privacy</a>${user?html`<a className=${a} href=${OPEN_APP_URL}>Open app</a>`:html`<a className=${a} href=${APP_URL}>Sign in</a>`}</div>
  </div></footer>`;
}

/* ---------- APP ---------- */
function App(){
  // One quiet same-origin check; any failure means "not signed in".
  const [user,setUser]=useState(null);
  useEffect(()=>{let live=true;
    fetch('/api/auth/me',{credentials:'same-origin'}).then(r=>r.ok?r.json():null).then(u=>{if(live&&u&&u.username)setUser({name:u.username})}).catch(()=>{});
    return()=>{live=false}},[]);
  return html`<div>
    <${Nav} user=${user}/>
    <main><${BrandHero} user=${user}/><${Sample}/><${Doors} user=${user}/><${Pricing} user=${user}/><${Final} user=${user}/></main>
    <${Footer} user=${user}/>
  </div>`;
}
/* Someone who arrived with no source and leaves by the sample is counted as "sample" if they sign up. First touch still wins. */
document.addEventListener('click',e=>{const a=e.target.closest&&e.target.closest('a[href="'+SAMPLE_URL+'"]');if(!a)return;
  try{if(!localStorage.getItem('ll_signup_src'))localStorage.setItem('ll_signup_src','sample')}catch(x){}});
ReactDOM.createRoot(document.getElementById('root')).render(React.createElement(App));
})();
