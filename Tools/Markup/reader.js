// Build-time modules only. The shipped document is self-contained and offline.
import {fromMarkdown} from 'mdast-util-from-markdown';
import {gfm} from 'micromark-extension-gfm';
import {gfmFromMarkdown} from 'mdast-util-gfm';
import {math} from 'micromark-extension-math';
import {mathFromMarkdown} from 'mdast-util-math';
import katex from 'katex';
import {decodeString} from 'micromark-util-decode-string';

const view = document.querySelector('#viewport'), body = document.querySelector('#article');
const extension = {extensions:[gfm(),math()], mdastExtensions:[gfmFromMarkdown(),mathFromMarkdown()]};
const post = (kind, data={}) => window.webkit?.messageHandlers?.folio?.postMessage({kind, token, ...data});
let token='', raw='', leaves=[], defs=new Map(), current=0, pageCount=1, starts=[0], tick=0, marks=[], search=null, base=0, prefix=0;
const clamp=(n,min,max)=>Math.max(min,Math.min(n,max));
const el=(tag,cls)=>{const e=document.createElement(tag);if(cls)e.className=cls;return e};
const safeURL=s=>{try {const u=new URL(s);return ['https:','http:'].includes(u.protocol)&&!u.username&&!u.password?u.href:null}catch{return null}};
// Translate equal-length TeX delimiters outside verbatim source. Preserve source offsets.
let priceMask='';
function alternate(s){
  priceMask='';if(!/[\\$]/.test(s))return s;
  const ignore=[];const walk=n=>{if(['code','inlineCode','html'].includes(n.type)){ignore.push([n.position.start.offset,n.position.end.offset]);return}for(const c of n.children||[])walk(c)};
  // The ordinary CommonMark parse knows exactly where multiline code spans and fenced blocks end.
  if(s.includes('\\(')||s.includes('\\['))walk(fromMarkdown(s,{extensions:[gfm()],mdastExtensions:[gfmFromMarkdown()]}));
  priceMask=['\ue000','\ue001','\ue002'].find(c=>!s.includes(c))||'';
  const edits=new Map();let opened=null,ip=0;
  for(let i=0;i<s.length;i++){
    if(ip<ignore.length&&i>=ignore[ip][0]){i=ignore[ip++][1]-1;opened=null;continue}
    if(s[i]==='\\'&&i+1<s.length){let j=i++,c=s[i];if(c==='('||c==='[')opened={j,c};
      else if(opened&&((c===')'&&opened.c==='(')||(c===']'&&opened.c==='['))){
        edits.set(opened.j,'$$');edits.set(j,'$$');opened=null
      }continue
    }
    if(s[i]==='$'&&priceMask&&s[i-1]!=='$'&&/[0-9]/.test(s[i+1]||' ')&&!/^\$\d+(?:[.,]\d+)*(?:\$|[+*/^_={}\\-])/.test(s.slice(i,i+80)))edits.set(i,priceMask);
  }
  if(!edits.size)return s;let p=0,parts=[];
  for(const [at,repl] of [...edits].sort((a,b)=>a[0]-b[0])){parts.push(s.slice(p,at),repl);p=at+repl.length}
  parts.push(s.slice(p));return parts.join('')
}
function spanFor(n,e,display,atomic=false){
  const a=n.position?.start.offset??0,b=n.position?.end.offset??a,source=raw.slice(a,b);
  let at=display?source.indexOf(display):-1;
  if(!display || at<0 || source.indexOf(display,at+1)>=0) at=-1;
  const same=!atomic&&at>=0;
  const item={e,a:same?a+at:a,b:same?a+at+display.length:b,exact:same,node:same?e.firstChild:null};
  if(item.b>item.a){e.dataset.leaf=String(leaves.length);leaves.push(item)}
  return e
}
function leaf(n,tag,text,cls){const e=el(tag,cls);e.textContent=text;return spanFor(n,e,text)}
// Keep ordinary letters selectable even when the same text leaf also contains an escape,
// entity or a multi-line quote's source prefix. Only indivisible entities map as whole atoms.
function mappedText(n,value){
  const a=n.position.start.offset,b=n.position.end.offset,src=raw.slice(a,b);
  if(src===value)return leaf(n,'span',value);
  const units=[];let i=0,j=0;
  while(i<src.length&&j<value.length){
    if(src[i]==='\\'&&src[i+1]===value[j]&&/[!-\/:-@\[-`{-~]/.test(value[j])){i++;continue}
    if(src[i]==='&'){const m=/^&(?:#\d{1,7}|#[xX][a-f0-9]{1,6}|[a-z][a-z0-9]{0,31});/i.exec(src.slice(i,i+36));
      if(m){const v=decodeString(m[0]);if(v!==m[0]&&value.startsWith(v,j)){units.push([a+i,a+i+m[0].length,v,false]);i+=m[0].length;j+=v.length;continue}}}
    if(src[i]===value[j]){const from=i,to=j;do{i++;j++}while(i<src.length&&j<value.length&&src[i]===value[j]&&src[i]!=='&');
      units.push([a+from,a+i,value.slice(to,j),true]);continue}
    if(i>0&&src[i-1]==='\n'){const m=/^(?:[ \t]*(?:>[ \t]?))+[ \t]*|^[ \t]+/.exec(src.slice(i));if(m){i+=m[0].length;continue}}
    return spanFor(n,Object.assign(el('span'),{textContent:value}),null,true)
  }
  if(j!==value.length||i!==src.length)return spanFor(n,Object.assign(el('span'),{textContent:value}),null,true);
  const out=el('span');
  for(const [start,end,text,exact] of units){const child=el('span');child.textContent=text;
    spanFor({position:{start:{offset:start},end:{offset:end}}},child,exact?text:null,!exact);out.append(child)}
  return out
}
function inlineRaster(url){
  const m=/^data:image\/(png|jpeg);base64,([a-z0-9+/=]{1,300000})$/i.exec(url||'');if(!m)return false;
  let b;try{b=Uint8Array.from(atob(m[2]),c=>c.charCodeAt(0))}catch{return false}
  const dim=(w,h)=>w>0&&h>0&&w<=4096&&h<=4096&&w*h<=4194304;
  const u16=i=>b[i]*256+b[i+1],u32=i=>u16(i)*65536+u16(i+2);
  if(m[1].toLowerCase()==='png')return b.length>=33&&u32(0)===0x89504e47&&u32(4)===0x0d0a1a0a&&u32(12)===0x49484452&&dim(u32(16),u32(20));
  if(b[0]!==255||b[1]!==216)return false;
  for(let i=2;i+9<b.length;){if(b[i++]!==255)return false;while(b[i]===255)i++;const t=b[i++];if(t===0xda||t===0xd9)return false;
    const n=u16(i);if(n<2||i+n>b.length)return false;if(t===0xc0||t===0xc1||t===0xc2)return dim(u16(i+5),u16(i+3));i+=n}
  return false
}
function make(n,depth=0){
  const a=n.position?.start.offset||0,b=n.position?.end.offset||a;
  if(depth>64)return leaf(n,'span',raw.slice(a,b));
  let e;
  const children=()=>{for(const c of n.children||[]){const x=make(c,depth+1);if(x)e.append(x)}};
  switch(n.type){
  case 'root':e=el('div');children();return e;
  case 'text':return mappedText(n,priceMask?n.value.replaceAll(priceMask,'$'):n.value);
  case 'inlineCode':return leaf(n,'code',priceMask?n.value.replaceAll(priceMask,'$'):n.value);
  case 'code':
    if(n.lang==='math' && n.value.trim() && n.value.length<=4096){
      e=el('div','math block');try{katex.render(n.value,e,{output:'mathml',displayMode:true,throwOnError:true,trust:false,maxSize:15,maxExpand:300,macros:{}});e.setAttribute('aria-label',n.value);return spanFor(n,e,null,true)}catch{}
    }
    e=el('pre');e.append(leaf(n,'code',priceMask?n.value.replaceAll(priceMask,'$'):n.value));return e;
  case 'html':return leaf(n,'code',n.value,'literal');
  case 'break':return spanFor(n,el('br'),null,true);
  case 'thematicBreak':return spanFor(n,el('hr'),null,true);
  case 'math':case 'inlineMath':{
    const expr=n.value, source=raw.slice(a,b),display=n.type==='math'||source.startsWith('$$')||source.startsWith('\\[');
    const closed=source.startsWith('\\(')?source.endsWith('\\)'):source.startsWith('\\[')?source.endsWith('\\]'):
      display&&n.type==='math'?/\n {0,3}\${2,}[ \t]*$/.test(source):true;
    if(!closed||!expr.trim()||expr.length>4096||(/^\$\d/.test(source)&&/\d/.test(raw[b]||' ')))return leaf(n,'code',source,'literal');
    e=el(display?'div':'span',display?'math block':'math');try {
      katex.render(expr,e,{output:'mathml',displayMode:display,throwOnError:true,trust:false,maxSize:15,maxExpand:300,strict:'ignore',macros:{}});
      e.setAttribute('aria-label',expr);
    }catch{return leaf(n,'code',source,'literal')}
    return spanFor(n,e,null,true)
  }
  case 'image':case 'imageReference':{
    const d=n.type==='image'?n:defs.get(n.identifier);
    if(inlineRaster(d?.url)){e=el('img');e.alt=n.alt||'内嵌图片';e.src=d.url;return spanFor(n,e,null,true)}
    e=el('span','image-alt');
    // Relative assets are not part of a standalone picked file. Never probe the file system or fetch a URL.
    e.textContent='[图片：'+(n.alt||'无替代文字')+']';if(d?.title)e.title=d.title;
    return spanFor(n,e,null,true)
  }
  case 'link':case 'linkReference':{
    const url=safeURL(n.url||defs.get(n.identifier)?.url);e=el(url?'a':'span');
    if(url){e.href=url;e.addEventListener('click',ev=>{ev.preventDefault();post('link',{url})})}
    children();return e
  }
  case 'definition':return null;
  case 'heading':e=el('h'+clamp(n.depth,1,6));break;
  case 'paragraph':e=el('p');break;
  case 'blockquote':e=el('blockquote');break;
  case 'strong':e=el('strong');break;
  case 'emphasis':e=el('em');break;
  case 'delete':e=el('del');break;
  case 'list':e=el(n.ordered?'ol':'ul');if(n.ordered&&n.start!=null)e.start=n.start;break;
  case 'listItem':e=el('li');if(typeof n.checked==='boolean'){e.dataset.task=n.checked?'☑':'☐';e.setAttribute('aria-label',n.checked?'已完成':'未完成')}break;
  case 'table':{
    e=el('div','table-scroll');const t=el('table');
    for(const [rowIdx,row] of n.children.entries()){const group=rowIdx===0?t.createTHead():(t.tBodies[0]||t.createTBody()),tr=group.insertRow();
      for(const [col,cell] of row.children.entries()){const c=el(rowIdx===0?'th':'td');
        if(n.align?.[col])c.style.textAlign=n.align[col];for(const child of cell.children){const z=make(child,depth+1);if(z)c.append(z)}tr.append(c)}
    }e.append(t);return e
  }
  case 'footnoteDefinition':e=el('aside');e.append(document.createTextNode('['+n.label+'] '));break;
  case 'footnoteReference':return leaf(n,'sup','['+n.label+']');
  default:if(!n.children)return leaf(n,'span',raw.slice(a,b));e=el('span')
  }
  children();return e
}
// A per-leaf mapping: unmodified text and code map by UTF-16 offset. Nonliteral transformations
// (equations, entities, structural punctuation) map to the entire verified source atom.
const yAbs=r=>r.top-view.getBoundingClientRect().top+view.scrollTop;
function rectAt(l,sourceOff){
  if(l.exact&&l.node?.nodeType===3&&l.node.length){
    const p=clamp(sourceOff-l.a,0,l.node.length-1),r=document.createRange();
    r.setStart(l.node,p);r.setEnd(l.node,p+1);const boxes=r.getClientRects();if(boxes.length)return boxes[0]
  }
  return l.e.getBoundingClientRect()
}
function leafAt(off){
  let lo=0,hi=leaves.length;while(lo<hi){const m=(lo+hi)>>1;if(leaves[m].b<=off)lo=m+1;else hi=m}
  return leaves[Math.min(lo,leaves.length-1)]
}
function offsetAt(y){
  if(y<=0||!leaves.length)return prefix;
  // Table columns share lines; select the first DOM leaf crossing the viewport top.
  for(const l of leaves){const bounds=l.e.getBoundingClientRect();if(yAbs(bounds)+bounds.height<y+0.5)continue;
    if(!l.exact||!l.node||yAbs(bounds)>=y)return l.a;
    let lo=l.a,hi=l.b;while(lo<hi){const mid=(lo+hi)>>1,r=rectAt(l,mid);if(yAbs(r)+r.height<y+0.5)lo=mid+1;else hi=mid}
    return lo
  }
  return raw.length
}
function stats(){
  const h=Math.max(1,view.clientHeight),top=view.scrollTop;
  current=clamp(Math.floor((top+2)/h),0,pageCount-1);if(top>0&&Math.ceil(top+h)>=view.scrollHeight-1)current=pageCount-1;
  const a=offsetAt(top),b=top+h>=view.scrollHeight-1?raw.length:offsetAt(top+h);
  post('page',{page:current+1,total:pageCount,a:Math.max(0,a-prefix),b:Math.max(0,b-prefix)})
}
function layout(target){
  pageCount=Math.max(1,Math.ceil(view.scrollHeight/Math.max(1,view.clientHeight)));
  if(target!=null){const l=leafAt(target),y=l?yAbs(rectAt(l,target)):0;
    view.scrollTop=target<=prefix?0:Math.floor(Math.max(0,y)/Math.max(1,view.clientHeight))*view.clientHeight}
  stats()
}
function point(node,off,end){
  const e=(node.nodeType===1?node:node.parentElement)?.closest('[data-leaf]');if(!e)return null;
  const l=leaves[Number(e.dataset.leaf)];return l.exact&&node===l.node?clamp(l.a+off,l.a,l.b):(end?l.b:l.a)
}
function updateSelection(){
  const sel=getSelection();if(!sel.rangeCount||sel.isCollapsed){post('selection',{a:0,b:0});return}
  const r=sel.getRangeAt(0),a=point(r.startContainer,r.startOffset,false),b=point(r.endContainer,r.endOffset,true);
  if(a!==null&&b!==null&&a>=prefix&&b>a)post('selection',{a:a-prefix,b:b-prefix})
  else post('selection',{a:0,b:0})
}
function asHighlight(items){const h=new Highlight();for(const r of items)h.add(r);return h}
function decorate(m,s){
  marks=m;search=s;for(const l of leaves)l.e.classList.remove('atom-mark','atom-search');
  const hi=[],found=[];
  const paint=(a,b,arr,cls)=>{
    a+=prefix;b+=prefix;let lo=0,hi=leaves.length;
    while(lo<hi){const mid=(lo+hi)>>1;if(leaves[mid].b<=a)lo=mid+1;else hi=mid}
    for(let i=lo;i<leaves.length&&leaves[i].a<b;i++){const l=leaves[i];
      if(l.exact&&l.node&&window.CSS?.highlights&&typeof Highlight!=='undefined'){const r=document.createRange();r.setStart(l.node,clamp(a-l.a,0,l.node.length));r.setEnd(l.node,clamp(b-l.a,0,l.node.length));arr.push(r)}
      else l.e.classList.add(cls)
    }
  };
  for(const x of m)paint(x[0],x[1],hi,'atom-mark');if(s)paint(s[0],s[1],found,'atom-search');
  if(window.CSS?.highlights&&typeof Highlight!=='undefined'){CSS.highlights.set('folio-mark',asHighlight(hi));CSS.highlights.set('folio-search',asHighlight(found))}
}
window.folio={
  load(opts){
    body.classList.toggle('mixed',opts.mixed===true);token=opts.token;base=opts.base||0;prefix=(opts.prefix||'').length;raw=(opts.prefix||'')+opts.text;leaves=[];defs=new Map();
    body.replaceChildren();view.scrollTop=0;let tree;
    if(raw.length<=300000){try{tree=fromMarkdown(alternate(raw),extension)}catch{}}
    if(tree){for(const n of tree.children)if(n.type==='definition')defs.set(n.identifier,n);body.append(make(tree))}
    else {const n={position:{start:{offset:prefix},end:{offset:raw.length}}};body.append(leaf(n,'pre',opts.text,'literal'))}
    this.style(opts.style);decorate(opts.marks||[],opts.search||null);
    layout((opts.offset||0)+prefix);
    for(const img of body.querySelectorAll('img'))img.addEventListener('load',()=>layout(null),{once:true});
  },
  style(s){for(const [k,v] of Object.entries(s||{}))body.style.setProperty('--'+k,String(v));document.body.style.backgroundColor=s?.paper||'#fff'},
  jump(n){layout(n+prefix)},decorate,
  step(d){const h=Math.max(1,view.clientHeight);
    if((d<0&&view.scrollTop<=1)||(d>0&&Math.ceil(view.scrollTop+h)>=view.scrollHeight-1)){post('chapter',{direction:d});return}
    view.scrollTop=clamp((current+d)*h,0,view.scrollHeight-h);stats()
  },clearSelection(){getSelection()?.removeAllRanges()}
};
let t=null, resizeTimer;view.addEventListener('touchstart',e=>{const p=e.touches[0];t=[p.clientX,p.clientY,!!e.target.closest('.table-scroll,pre,.math.block')]},{passive:true});
view.addEventListener('touchend',e=>{if(!t)return;const p=e.changedTouches[0],dx=p.clientX-t[0],dy=p.clientY-t[1];
  if(!t[2]&&Math.abs(dx)>55&&Math.abs(dx)>1.5*Math.abs(dy)&&getSelection().isCollapsed)window.folio.step(dx<0?1:-1);t=null},{passive:true});
view.addEventListener('scroll',()=>{clearTimeout(tick);tick=setTimeout(stats,90)},{passive:true});
window.addEventListener('resize',()=>{clearTimeout(resizeTimer);resizeTimer=setTimeout(()=>layout(null),75)});
document.addEventListener('selectionchange',updateSelection);
document.addEventListener('click',e=>{if(!e.target.closest('a')&&getSelection().isCollapsed)post('chrome')});

