// Node 18+. Exports the same paths used by the prototype, with no network or dependencies.
import { readFile, mkdir, readdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
const out = process.argv[2];
if (!out) throw new Error('请指定输出目录');
const html = await readFile(new URL('./index.html', import.meta.url), 'utf8');
const symbols = [...html.matchAll(/<symbol id="i-([a-z]+)-(ink|day|night)" viewBox="0 0 32 32">(.*?)<\/symbol>/gs)];
const ids = new Set(symbols.map(([,key,style]) => key + '-' + style));
if (ids.size !== symbols.length || !ids.size) throw new Error('图标缺失或标识重复');
for (const [, key] of symbols) {
  for (const style of ['ink','day','night']) {
    if (!ids.has(key + '-' + style)) throw new Error(key + ' 缺少 ' + style);
  }
}
await mkdir(out, { recursive: true });
if ((await readdir(out)).length) throw new Error('请选择空目录，避免改写现有图标');
for (const [, key, style, body] of symbols) {
  const xml = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">${body}</svg>\n`;
  await writeFile(join(out,key + '-' + style + '.svg'),xml,{flag:'wx'});
}
console.log(`已导出 ${symbols.length/3} 组图标，共 ${symbols.length} 份矢量文件。`);
