import {build} from 'esbuild';
import {gzipSync} from 'node:zlib';
import {readFile,writeFile,mkdir} from 'node:fs/promises';
import {resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
const [desktopDir, outDir='built', cadExample='runtime/cad.example', uiExample='runtime/ui.example']=process.argv.slice(2);
if(!desktopDir)throw Error('Usage: build-editor <axiom-out-web> [out]');
const root=resolve(desktopDir), out=resolve(outDir);
const src=name=>readFile(resolve(root,name),'utf8');
const sha=(await src('source-commit.txt')).trim();
if(!/^[a-f0-9]{40}$/.test(sha))throw Error('Missing canonical Axiom source commit');
const resources={};
const assets={};
for(const name of ['axiom_core.wasm','FiraCodeNerdFont-SemiBold.woff2','JetBrainsMono-Variable.woff2','preact.js']){
  const raw=await readFile(resolve(root,name)),data=gzipSync(raw,{level:9});
  assets[name]=[];
  for(let offset=0;offset<data.length;offset+=220000){
    const uri='ui://axiom/assets/'+sha+'/'+name+'/'+assets[name].length;
    assets[name].push(uri);
    resources[uri]=data.subarray(offset,offset+220000).toString('base64');
  }
}
const policy="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; connect-src 'none'; base-uri 'none'; form-action 'none'";
const meta='<meta http-equiv="Content-Security-Policy" content="'+policy+'">';
const originalEmbed=await src('embed.html');
if(!originalEmbed.includes('document.write(String(event.data.html));'))throw Error('Canonical embed document changed');
const embed=originalEmbed
 .replace('<meta charset="utf-8">','<meta charset="utf-8">'+meta)
 .replace('document.write(String(event.data.html));','document.write('+JSON.stringify(meta)+' + String(event.data.html));');
const paths=await src('embeds.js');
if((paths.match(/\.src = "embed\.html"/g)??[]).length!==2)throw Error('Canonical embed loader changed: review host integration');
const manifest={sha,assets,design:await src('editor.axiom'),examples:{cad:await readFile(cadExample,'utf8'),ui:await readFile(uiExample,'utf8')}};
const bridge=fileURLToPath(new URL('./editor-bridge.mjs',import.meta.url));
const entry={contents:`import ${JSON.stringify(bridge)};\nimport ${JSON.stringify(resolve(root,'app.js'))};`,resolveDir:process.cwd(),loader:'js'};
const js=await build({stdin:entry,bundle:true,format:'iife',minify:true,target:'es2022',loader:{'.example':'text'},write:false,plugins:[{name:'axiom-host-assets',setup(plugin){
  plugin.onResolve({filter:/asset-manifest\.json$/},()=>({path:'manifest',namespace:'axiom-assets'}));
  plugin.onLoad({filter:/.*/,namespace:'axiom-assets'},()=>({contents:JSON.stringify(manifest),loader:'json'}));
  plugin.onLoad({filter:/[\\/]embeds\.js$/},args=>args.path===resolve(root,'embeds.js')?{contents:paths.replaceAll('.src = "embed.html"','.srcdoc = '+JSON.stringify(embed)),resolveDir:root,loader:'js'}:null);
}}]});
const chatStyle=`#chat-scratch{opacity:.65;font-size:11px;margin-left:8px}
#chat-view-picker{display:flex;gap:4px;margin-left:6px;flex:none}
#chat-view-picker button{white-space:nowrap} #chat-view-picker button[hidden]{display:none!important}
#chat-view-picker button[aria-pressed="true"]{background:var(--accent);color:var(--accent-ink)}
body[data-chat-view="code"] nav,body[data-chat-view="preview"] nav,
body:is([data-chat-view="code"],[data-chat-view="preview"]) header :is(#files-toggle,#play,.switch,#focus-toggle,#picture-toggle,#settings-toggle,#copy-link),
body:is([data-chat-view="code"],[data-chat-view="preview"]) main :is(.divider,.settings),
body[data-chat-view="code"] .picture,body[data-chat-view="preview"] .pane,body[data-chat-view="preview"] .kinds{display:none!important}
body[data-chat-view="preview"] main .picture{display:flex!important;flex:1!important;width:100%!important;max-width:none!important}
body[data-chat-view="preview"] main .picture .model{min-height:0}
@media(max-width:480px){body:is([data-chat-view="code"],[data-chat-view="preview"]) header #chat-scratch{display:none}}
`;
const css=(await src('style.css')).replace(/@font-face\s*\{[^}]+\}/g,'')+'\n'+chatStyle;

const html=await src('index.html');
if(!html.includes('<link rel="stylesheet" href="style.css">')||!html.includes('<script type="module" src="app.js"></script>'))throw Error('Canonical HTML entry tags changed');
const zipped=gzipSync(js.outputFiles[0].text,{level:9}).toString('base64');
const boot='(()=>{const boot=document.documentElement.dataset;boot.axiomBoot="unpacking";const fail=(e)=>{boot.axiomBoot="failed";const status=document.querySelector("#status");if(status)status.textContent="Editor startup failed: "+String(e?.message??e).slice(0,150);};addEventListener("error",e=>fail(e.error??e.message));const blob=new Blob([Uint8Array.from(atob('+JSON.stringify(zipped)+'),c=>c.charCodeAt(0))]);new Response(blob.stream().pipeThrough(new DecompressionStream("gzip"))).text().then(code=>{boot.axiomBoot="executing";const script=document.createElement("script");script.textContent=code;document.body.append(script);if(boot.axiomBoot==="executing")boot.axiomBoot="started";}).catch(fail);})();';
const page=html.replace('<link rel="stylesheet" href="style.css">',()=>'<style>'+css+'</style>')
 .replace('<script type="module" src="app.js"></script>','')
 .replace('</body>',()=>'<script>'+boot+'</script></body>')
 .replace('<title>Axiom editor</title>','<title>Axiom Workbench</title>');
await mkdir(out,{recursive:true});
await writeFile(resolve(out,'desktop-editor.html'),page);
await writeFile(resolve(out,'editor-assets.json'),JSON.stringify({sha,assets,resources}));
