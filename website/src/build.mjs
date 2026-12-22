// Publish plain static files, so the existing Pages job and update feed stay independent.
import { build } from "esbuild";
import { createElement } from "react";
import { renderToString } from "react-dom/server";
import { readFile, writeFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const require = createRequire(import.meta.url);
process.chdir(fileURLToPath(new URL(".", import.meta.url)));
const common = {
  bundle: true, jsx: "automatic", charset: "utf8", write: false,
  define: { "process.env.NODE_ENV": '"production"' },
};
const server = await build({
  ...common, entryPoints: ["page.tsx"], platform: "node", packages: "external",
  format: "cjs", loader: { ".css": "empty" }
});
const page = { exports: {} };
new Function("require", "module", server.outputFiles[0].text)(require, page);
const html = renderToString(createElement(page.exports.default));
const client = await build({
  ...common, entryPoints: ["client.tsx"], outfile: "../assets/home.js",
  minify: true, format: "iife", target: ["safari16", "chrome110"], legalComments: "inline",
});
const result = "/*! Third-party licenses: home-licenses.txt */\n" +
  client.outputFiles.find(f => f.path.endsWith(".js")).text;
const licenses = await Promise.all(["react", "react-dom", "scheduler", "lucide-react", "tailwindcss"].map(async name => {
  const path = join(dirname(require.resolve(name + "/package.json")), "LICENSE");
  return name + "\n\n" + (await readFile(path, "utf8")).trim();
}));
// R2 uses custom class names. Include its original Tailwind reset, not unused utility classes.
const globals = await readFile("globals.css", "utf8");
const reset = await readFile(require.resolve("tailwindcss/preflight.css"), "utf8");
const css = globals.replace('@import "tailwindcss";', () => "@layer base {\n" + reset + "\n}") + "\n" +
  client.outputFiles.find(f => f.path.endsWith(".css")).text;
const revision = createHash("sha256").update(result).update(css).update(html).digest("hex").slice(0, 12);
const shell = await readFile("shell.html", "utf8");
await Promise.all([
  writeFile("../assets/home-licenses.txt", licenses.join("\n\n") + "\n"),
  writeFile("../assets/home.js", result), writeFile("../assets/home.css", css),
  writeFile("../index.html", shell.replaceAll("REVISION", revision).replace("<!--HOME-->", () => html))
]);
console.log("Built Nearpane homepage", revision);
