// Run with Node 18+ in a checkout. Requires no packages or network access.
// node export-icons.mjs /path/to/an/empty/directory
import { readFile, mkdir, readdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
const output = process.argv[2];
if (!output) throw new Error("请指定输出目录");
const html = await readFile(new URL('./index.html', import.meta.url), 'utf8');
const pairs = [...html.matchAll(/(<linearGradient id="t([a-z]+)"[^>]*>.*?<\/linearGradient>)<symbol id="i-\2" viewBox="0 0 32 32">(.*?)<\/symbol>/gs)];
if (!pairs.length) throw new Error('未读到图标');
await mkdir(output, { recursive: true });
if ((await readdir(output)).length) throw new Error('请选择空目录，避免改写现有图标');
for (const [, gradient, id, drawing] of pairs) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><defs>${gradient}</defs>${drawing}</svg>\n`;
  await writeFile(join(output, id + '.svg'), svg, { flag: 'wx' });
}
console.log(`已导出 ${pairs.length} 个图标文件`);
