// Node 18+. Read the same vector paths the window uses. No network or dependencies.
import { readFile, mkdir, readdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
const out = process.argv[2];
if (!out) throw new Error('请指定一个空目录，或指定以 .xcassets 结尾的空目录');
const catalog = out.endsWith('.xcassets');
const html = await readFile(new URL('./index.html', import.meta.url), 'utf8');
const symbols = [...html.matchAll(/<symbol id="i-([a-z]+)-(regular|small|selected)" viewBox="0 0 24 24">(.*?)<\/symbol>/gs)];
const ids = new Set(symbols.map(([,key,style]) => key + '-' + style));
if (ids.size !== symbols.length || ids.size !== 38) throw new Error('图标缺失或标识重复');
for (const key of ['note','shots','todo','music','modules','dot']) {
  if (!ids.has(key+'-selected')) throw new Error(key + ' 缺少选中态');
}
for (const [, key] of symbols) {
  for (const style of ['regular','small']) {
    if (!ids.has(key + '-' + style)) throw new Error(key + ' 缺少 ' + style);
  }
}
await mkdir(out, { recursive:true });
if ((await readdir(out)).length) throw new Error('请选择空目录，避免改写现有图标');
const write = (dir,file,data) => writeFile(join(dir,file),data,{flag:'wx'});
const manifest = (dir,data) => write(dir,'Contents.json',
  JSON.stringify({...data,info:{author:'xcode',version:1}},null,2)+'\n');
if (catalog) await manifest(out,{});
for (const [, key, style, paths] of symbols) {
  const stem = (catalog?'nearpane-':'') + key + '-' + style;
  const filename = stem + '.svg';
  const dir = catalog ? join(out,stem+'.imageset') : out;
  if (catalog) {
    await mkdir(dir);
    await manifest(dir,{
      images:[{idiom:'universal',filename}],
      properties:{'preserves-vector-representation':true,'template-rendering-intent':'template'}
    });
  }
  const body = catalog ? paths.replaceAll('currentColor','#000000') : paths;
  await write(dir,filename,`<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">${body}</svg>\n`);
}
console.log(`已导出 ${new Set(symbols.map(([,k])=>k)).size} 组图标，共 ${symbols.length} 份矢量文件。`);
