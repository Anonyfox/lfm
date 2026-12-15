(* The browser side of lfm dev (section 9), injected into served pages only. It listens on
   /_dev/events: a change that lists this page reloads it (scroll kept), one that only changed its
   stylesheets swaps them in place, and every change refreshes the overlay: this page's errors over
   its last good version, and a small count of its warnings in a corner. *)

let script =
  {js|<script data-lfm-dev>(()=>{
const page=decodeURIComponent(location.pathname.replace(/\/index\.html$/,'/'));
const query='?page='+encodeURIComponent(page);
const key='lfm-dev-scroll:'+page;
const saved=sessionStorage.getItem(key);
if(saved!==null){sessionStorage.removeItem(key);const [x,y]=saved.split(',').map(Number);addEventListener('load',()=>scrollTo(x,y));}
const esc=s=>String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
let box=null,badge=null;
function show(f){
  const mine=f.pages[page]||{errors:[],warnings:[]};
  const errors=mine.errors.concat(f.site.errors);
  if(box){box.remove();box=null}
  if(badge){badge.remove();badge=null}
  if(errors.length){
    box=document.createElement('div');
    box.setAttribute('data-lfm-dev','');
    box.style.cssText='position:fixed;inset:0;z-index:2147483647;background:rgba(20,20,24,.92);color:#f4f4f5;font:14px/1.5 ui-monospace,monospace;padding:32px;overflow:auto';
    box.innerHTML='<div style="max-width:960px;margin:auto"><p style="color:#fca5a5;font-weight:bold">lfm: '+errors.length+' error'+(errors.length>1?'s':'')+' · showing the last good version</p>'+errors.map(e=>'<div style="margin:16px 0;padding:12px 16px;border-left:3px solid #f87171;background:#27272a"><div><b>'+esc(e.rule)+'</b> <span style="color:#a1a1aa">'+esc(e.where)+' · '+esc(e.by)+'</span></div><div>'+esc(e.message)+'</div><div style="color:#86efac">fix '+esc(e.fix)+'</div><a style="color:#bfdbfe" href="/_dev/rules/'+encodeURIComponent(e.rule)+'">lfm rules '+esc(e.rule)+'</a></div>').join('')+'</div>';
    document.body.appendChild(box);
  }
  const w=mine.warnings.length;
  if(w&&!errors.length){
    badge=document.createElement('button');
    badge.setAttribute('data-lfm-dev','');
    badge.textContent=w+' warning'+(w>1?'s':'');
    badge.style.cssText='position:fixed;right:12px;bottom:12px;z-index:2147483647;font:12px ui-monospace,monospace;background:#fbbf24;color:#1c1917;border:0;border-radius:4px;padding:4px 8px;cursor:pointer';
    badge.onclick=()=>alert(mine.warnings.map(e=>e.rule+'  '+e.where+' · '+e.by+'\n'+e.message+'\nfix '+e.fix).join('\n\n'));
    document.body.appendChild(badge);
  }
}
function refresh(){fetch('/_dev/findings.json'+query).then(r=>r.json()).then(show).catch(()=>{})}
async function swap(){
  const html=await (await fetch(location.href,{cache:'no-store'})).text();
  const doc=new DOMParser().parseFromString(html,'text/html');
  const sel='link[rel~="stylesheet"],style:not([data-lfm-dev])';
  document.querySelectorAll(sel).forEach(n=>n.remove());
  doc.querySelectorAll(sel).forEach(n=>document.head.appendChild(document.importNode(n,true)));
}
const es=new EventSource('/_dev/events'+query);
es.onmessage=m=>{
  const c=JSON.parse(m.data);
  if(c.reload.includes(page)||page==='/_dev/'||page==='/_dev/frames/'){sessionStorage.setItem(key,scrollX+','+scrollY);location.reload();return}
  if(c.css.includes(page))swap();
  if(!page.startsWith('/_dev/'))refresh();
};
if(!page.startsWith('/_dev/'))refresh();
})();</script>|js}
