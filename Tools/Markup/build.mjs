import {build} from 'esbuild';
import fs from 'node:fs';import path from 'node:path';import {fileURLToPath} from 'node:url';
const directory=path.dirname(fileURLToPath(import.meta.url));
process.chdir(directory);
const result=await build({absWorkingDir:directory,entryPoints:['./reader.js'],bundle:true,minify:true,write:false,platform:'browser',target:'safari17',legalComments:'none',metafile:true});
const src=result.outputFiles[0].text.replace(/<\/script/gi,'<\\/script');
const linkIcon=fs.readFileSync('../../Folio/Assets.xcassets/FolioSymbols/FolioSymbol-link-light-21.imageset/FolioSymbol-link-light-21.svg','utf8');
const mask='url("data:image/svg+xml,'+encodeURIComponent(linkIcon)+'")';
const html=fs.readFileSync('template.html','utf8')
  .replace('/* FOLIO_LINK_ICON */',()=>mask).replace('/* FOLIO_BUNDLE */',()=>src);
fs.writeFileSync('../../Folio/Reader/Rich/FolioMarkup.html',html);
// Collect the actual transitive licenses, not just direct dependency acknowledgements.
let licenses='Folio Markdown renderer — offline dependencies\n\n';
const packages=new Set(Object.keys(result.metafile.inputs).filter(p=>p.startsWith('node_modules/')).map(p=>{
  const a=p.slice(13).split('/');return a[0].startsWith('@')?a.slice(0,2).join('/'):a[0]
}));
for(const name of [...packages].sort()){
  const dir=path.join('node_modules',name),meta=JSON.parse(fs.readFileSync(dir+'/package.json','utf8'));
  const file=fs.readdirSync(dir).find(p=>/^license(?:\..+)?$/i.test(p));
  if(!file)throw Error('Missing license: '+name);
  licenses+=name+' '+meta.version+' ('+meta.license+')\n'+fs.readFileSync(path.join(dir,file),'utf8').trim()+'\n\n';
}
fs.writeFileSync('../../Folio/Reader/Rich/MarkupNotices.txt',licenses);
