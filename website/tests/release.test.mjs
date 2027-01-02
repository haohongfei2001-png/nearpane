import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const source = await readFile(new URL('../assets/release.js', import.meta.url), 'utf8');
const { qualifiedRelease, displayRelease } = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
const checked = ['signed','notarized','gatekeeper','cleanInstall','realMusicPlayback','realScreenshotAttachment'];
const good = {schemaVersion:1,product:'Nearpane',version:'0.0.0',build:101,status:'GO',publishedAt:'2026-11-29T12:00:00Z',sourceCommit:'a'.repeat(40),minimumMacOS:'26.0',architecture:'arm64',releaseURL:'https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.0',download:{url:'https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.0/Nearpane-0.0.0-101-arm64.dmg',bytes:24680000,sha256:'b'.repeat(64)},verification:Object.fromEntries(checked.map(name=>[name,true])),compatibility:{players:['Apple Music (local tracks)'],browsers:['Chrome'],aiDestinations:['ChatGPT']}};
const manifest = JSON.parse(await readFile(new URL('../release.json', import.meta.url), 'utf8'));
assert(['HOLD', 'READY_FOR_PUBLIC_READBACK', 'GO'].includes(manifest.status), 'Unknown checked-in release status');
if (manifest.status === 'HOLD') {
  assert.equal(manifest.download, null);
  assert.equal(qualifiedRelease(manifest), null);
} else {
  const published = qualifiedRelease(manifest);
  assert(published, 'Checked-in public manifest must qualify');
  assert.equal(published.download.url, manifest.download.url);
  assert.equal(published.download.filename, `Nearpane-${manifest.version}-${manifest.build}-arm64.dmg`);
}
for (const status of ['HOLD','READY','DRAFT','go','',null,undefined]) {
  assert.equal(qualifiedRelease({...good,status}),null,`Unqualified status: ${status}`);
}

function displayFixture() {
  const element = (textContent = '') => ({
    textContent, href:'release-notes.html', hidden:true, attributes:new Map([['target','_blank']]),
    removeAttribute(name) { this.attributes.delete(name); },
    setAttribute(name,value) { this.attributes.set(name,value); }
  });
  const status = element(), faq = element(), download = element(), releaseLink = element();
  const notice = element('正式安装包已完成本页所列的签名、公证与发行验收。');
  const details = element(), hold = element();
  hold.hidden = false;
  const nodes = new Map([
    ['[data-release-status]',[status]], ['[data-download-faq]',[faq]],
    ['[data-download-link]',[download]], ['[data-release-url]',[releaseLink]],
    ['[data-release-only]',[notice,details]], ['.document-notice [data-release-only]',[notice]],
    ['[data-hold-only]',[hold]]
  ]);
  return {document:{querySelectorAll:selector=>nodes.get(selector) || []},status,faq,download,releaseLink,notice,details,hold};
}

for (const status of ['GO','READY_FOR_PUBLIC_READBACK']) {
  const candidate = {...good,status};
  const release = qualifiedRelease(candidate);
  assert(release,`${status} with all evidence should allow the fixed download`);
  assert.equal(qualifiedRelease({...candidate,download:{...good.download,url:good.download.url.replace('-101-arm64.dmg','-100-arm64.dmg')}}),null,`${status}: stale build 100 asset`);
  assert.equal(qualifiedRelease({...candidate,verification:undefined}),null,`${status}: absent verification evidence`);
  for (const check of checked) assert.equal(qualifiedRelease({...candidate,verification:{...good.verification,[check]:false}}),null,`${status}: ${check} is required`);
  for (const [key,value] of [['product','LyricTile'],['build',1],['minimumMacOS',null],['sourceCommit',null],['publishedAt',null],['architecture','unknown'],['releaseURL','https://github.com/haohongfei2001-png/nearpane/releases/latest']]) assert.equal(qualifiedRelease({...candidate,[key]:value}),null,`${status}: ${key}`);
  for (const url of [good.download.url.replace('Nearpane','LyricTile'),good.download.url.replace('/nearpane-v0.0.0/','/lyrictile-v1.0.0-build49/'),good.download.url.replace('github.com','github.com.evil.test'),good.download.url.replace('https:','http:'),good.download.url.replace('/download/nearpane-v0.0.0/','/latest/download/'),good.download.url+'?redirect=1',good.download.url.replace('-101-arm64.dmg','-101-x86_64.dmg'),good.download.url.replace('Nearpane-0.0.0-','Nearpane-5.22-')]) assert.equal(qualifiedRelease({...candidate,download:{...good.download,url}}),null,`${status}: ${url}`);
  for (const update of [{sha256:''},{sha256:'b'.repeat(63)},{bytes:0},{bytes:-1}]) assert.equal(qualifiedRelease({...candidate,download:{...good.download,...update}}),null,`${status}: corrupt download metadata`);
  assert.equal(qualifiedRelease({...candidate,compatibility:{players:[],browsers:[],aiDestinations:[]}}),null,`${status}: missing compatibility evidence`);

  const view = displayFixture();
  displayRelease(release,view.document);
  assert.equal(view.download.href,good.download.url,`${status}: fixed download is active`);
  assert.equal(view.download.attributes.has('target'),false);
  assert.equal(view.releaseLink.href,good.releaseURL);
  assert.equal(view.details.hidden,false,`${status}: integrity and compatibility details remain visible`);
  assert.equal(view.hold.hidden,true,`${status}: obsolete HOLD notice is hidden`);
  if (status === 'GO') {
    assert.match(view.status.textContent,/正式发行/);
    assert.match(view.faq.textContent,/已正式发行/);
    assert.equal(view.notice.hidden,false,'GO reveals the completed-acceptance notice');
  } else {
    assert.match(view.status.textContent,/发布验证中/);
    assert.match(view.faq.textContent,/发布验证/);
    assert.doesNotMatch(view.status.textContent + view.faq.textContent + view.releaseLink.textContent,/正式/);
    assert.equal(view.notice.hidden,true,'READY must not expose the static completed-acceptance claim');
  }
}
console.log('PASS: GO and READY fixed downloads, truthful transition copy, HOLD/unknown status rejection, required evidence, stale builds and corrupt metadata.');

// The owner-authorized scope is not a general release gate relaxation.
const scoped = {
  ...good, version:"0.0.12", build:132,
  sourceCommit:"8d66e76e8fd306e0ab379a396dff234b88815670",
  releaseURL:"https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.12",
  download:{...good.download,url:"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.12/Nearpane-0.0.12-132-arm64.dmg"},
  verification:{signed:true,notarized:true,gatekeeper:true,cleanInstall:true,automaticUpdate:true,updateDataPreservation:true},
  acceptanceScope:{result:"GO_UPDATE_QUALIFIED",limitation:"Other checks deferred by owner."}
};
assert(qualifiedRelease(scoped));
assert.equal(qualifiedRelease({...scoped,sourceCommit:"b".repeat(40)}),null);
for (const key of Object.keys(scoped.verification)) {
  assert.equal(qualifiedRelease({...scoped,verification:{...scoped.verification,[key]:false}}),null);
}
assert.equal(qualifiedRelease({...scoped,acceptanceScope:undefined}),null);
console.log("PASS: pinned 0.0.12 update-qualified publication scope");

const currentScope = {
  ...scoped, version:"0.0.20", build:141,
  sourceCommit:"8d70b9f5cd4596e24b132b10025a7959ce36a592",
  releaseURL:"https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.20",
  download:{bytes:152197673,sha256:"4d10f1a8af200fb25d7e5cbee35cadda34a7089c9c1147cbc6a4a7eb7a9578a5",
    url:"https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.20/Nearpane-0.0.20-141-arm64.dmg"},
  verification:{...scoped.verification,updateFailureRecovery:true,realMusicPlayback:true},
  acceptanceScope:{...scoped.acceptanceScope,fullProductAcceptance:"INCOMPLETE"}
};
assert(qualifiedRelease(currentScope));
for (const key of Object.keys(currentScope.verification)) {
  assert.equal(qualifiedRelease({...currentScope,verification:{...currentScope.verification,[key]:false}}),null);
}
for (const mismatch of [{sourceCommit:"d".repeat(40)}, {build:142},
    {download:{...currentScope.download,sha256:"f".repeat(64)}},
    {acceptanceScope:{...currentScope.acceptanceScope,limitation:" "}},
    {acceptanceScope:{...currentScope.acceptanceScope,fullProductAcceptance:"PASS"}}]) {
  assert.equal(qualifiedRelease({...currentScope,...mismatch}),null);
}
console.log("PASS: 141 scoped release is bound to source, exact DMG and actual update checks");

const signed143 = {
  ...scoped, version: "0.0.21", build: 143, minimumMacOS: "26.0",
  sourceCommit: "5ecb8d326ba75dd38e5a5fded5836beb21ffce99",
  releaseURL: "https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.21",
  download: {
    bytes: 209419162,
    sha256: "d9111441c5093799da30a74c87bf56ffa8fe1aa470af2d91b5d27ca2e584d111",
    url: "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.21/Nearpane-0.0.21-143-arm64.dmg"
  },
  verification: {...scoped.verification, updateFailureRecovery: true, combinedInstallRestart: true, outgoingUpdate: true},
  acceptanceScope: {...scoped.acceptanceScope, fullProductAcceptance: "INCOMPLETE"}
};
assert(qualifiedRelease(signed143));
for (const key of Object.keys(signed143.verification)) {
  assert.equal(qualifiedRelease({...signed143, verification: {...signed143.verification, [key]: false}}), null);
}
for (const change of [
  {sourceCommit: "d".repeat(40)}, {version: "0.0.22"}, {build: 144}, {minimumMacOS: "25.0"},
  {download: {...signed143.download, sha256: "a".repeat(64)}},
  {download: {...signed143.download, bytes: signed143.download.bytes-1}},
  {download: {...signed143.download, url: signed143.download.url.replace("-143-", "-144-")}},
  {acceptanceScope: {...signed143.acceptanceScope, limitation: " "}},
  {acceptanceScope: {...signed143.acceptanceScope, fullProductAcceptance: "PASS"}}
]) {
  assert.equal(qualifiedRelease({...signed143, ...change}), null);
  assert.equal(qualifiedRelease({...signed143, verification: {...signed143.verification, realMusicPlayback: true, realScreenshotAttachment: true}, ...change}), null);
}
console.log("PASS: 143 requires the signed install, recovery and outgoing upgrade scope and exact bytes");

const signed145 = {
  ...signed143, version: "0.0.22", build: 145,
  sourceCommit: "c4e072a1e3e29460c840c0157d0ecb43e63fedf4",
  releaseURL: "https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.22",
  download: {"url": "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.22/Nearpane-0.0.22-145-arm64.dmg", "bytes": 209772585, "sha256": "1d3c6798034690065a941be17630b673e4d3cff9595601e77c5f00eb78975f6c"},
  verification: {...signed143.verification, realMusicPlayback:true, realScreenshotAttachment:false},
};
assert(qualifiedRelease(signed145));
for (const key of Object.keys(signed145.verification)) {
  assert.equal(qualifiedRelease({...signed145, verification:{...signed145.verification, [key]:!signed145.verification[key]}}),null);
}
for (const change of [
  {sourceCommit:"a".repeat(40)}, {version:"0.0.23"}, {build:146}, {minimumMacOS:"25.0"},
  {download:{...signed145.download, sha256:"b".repeat(64)}},
  {download:{...signed145.download, bytes:signed145.download.bytes-1}},
  {download:{...signed145.download, url:signed143.download.url}},
  {acceptanceScope:{...signed145.acceptanceScope, limitation:" "}},
  {acceptanceScope:{...signed145.acceptanceScope, fullProductAcceptance:"PASS"}}
]) assert.equal(qualifiedRelease({...signed145, ...change}),null);
console.log("PASS: 145 exact signed download, scoped results and explicit limitations");

const signed147 = {
  "schemaVersion": 1,
  "product": "Nearpane",
  "version": "0.0.23",
  "build": 147,
  "status": "READY_FOR_PUBLIC_READBACK",
  "publishedAt": "2026-12-28T10:53:37Z",
  "sourceCommit": "f4367346a46922f7f3a110ff86d48797f13732e1",
  "minimumMacOS": "26.0",
  "architecture": "arm64",
  "releaseURL": "https://github.com/haohongfei2001-png/nearpane/releases/tag/nearpane-v0.0.23",
  "download": {
    "url": "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.23/Nearpane-0.0.23-147-arm64.dmg",
    "bytes": 210947254,
    "sha256": "7260b521b5bf866f185e280b52c0009ff771a19f64bfa021a7dea4c718490135"
  },
  "verification": {
    "signed": true,
    "notarized": true,
    "gatekeeper": true,
    "cleanInstall": true,
    "automaticUpdate": true,
    "updateDataPreservation": true,
    "realMusicPlayback": true,
    "realScreenshotAttachment": false,
    "updateFailureRecovery": true,
    "combinedInstallRestart": true,
    "outgoingUpdate": true
  },
  "compatibility": {
    "players": [
      "Apple Music"
    ],
    "browsers": [
      "Google Chrome 158.0.8127.108",
      "Microsoft Edge 158.0.4370.45"
    ],
    "aiDestinations": [
      "ChatGPT（chatgpt.com）"
    ]
  },
  "acceptanceScope": {
    "result": "GO_UPDATE_QUALIFIED",
    "fullProductAcceptance": "INCOMPLETE",
    "limitation": "未完整验证 dot 账号和网页附件、权限撤销与重新授权、真实麦克风、全部语音冲突恢复、满盘、跨屏与台前调度转场、M1 8 GB 和长时稳定性。专业语音转写可能出现数字或术语错误。"
  }
};
assert(qualifiedRelease(signed147));
for (const key of Object.keys(signed147.verification)) {
  assert.equal(qualifiedRelease({...signed147, verification:{...signed147.verification, [key]:!signed147.verification[key]}}),null);
}
for (const change of [
  {sourceCommit:"a".repeat(40)}, {version:"0.0.24"}, {build:146}, {minimumMacOS:"25.0"},
  {download:{...signed147.download, sha256:"b".repeat(64)}},
  {download:{...signed147.download, bytes:signed147.download.bytes-1}},
  {download:{...signed147.download, url:signed143.download.url}},
  {acceptanceScope:{...signed147.acceptanceScope, limitation:" "}},
  {acceptanceScope:{...signed147.acceptanceScope, fullProductAcceptance:"PASS"}}
]) assert.equal(qualifiedRelease({...signed147, ...change}),null);
console.log("PASS: 147 exact signed download, scoped results and explicit limitations");

if ([149, 151].includes(manifest.build)) {
  assert.equal(manifest.version, "0.0.24");
  assert(qualifiedRelease({...manifest, status:"READY_FOR_PUBLIC_READBACK"}));
  for (const key of Object.keys(manifest.verification)) {
    const verification = {...manifest.verification, [key]:!manifest.verification[key]};
    assert.equal(qualifiedRelease({...manifest, verification}), null);
  }
  for (const change of [
    {sourceCommit:signed147.sourceCommit}, {version:signed147.version}, {build:147}, {minimumMacOS:"25.0"},
    {download:{...manifest.download, sha256:signed147.download.sha256}},
    {download:{...manifest.download, bytes:manifest.download.bytes-1}},
    {download:{...manifest.download, url:signed147.download.url}},
    {acceptanceScope:{...manifest.acceptanceScope, limitation:" "}},
    {acceptanceScope:{...manifest.acceptanceScope, fullProductAcceptance:"PASS"}}
  ]) assert.equal(qualifiedRelease({...manifest, ...change}), null);
  console.log("PASS: 24 scoped manifest, prior build mixups and disclosure");
}

if (manifest.build === 151) {
  const oldTag = manifest.releaseURL.replace(/-b151$/, "");
  assert.notEqual(oldTag, manifest.releaseURL);
  const oldURL = manifest.download.url.replace("-b151/", "/").replace("-151-arm64", "-149-arm64");
  const original = {...manifest, build:149, releaseURL:oldTag,
    sourceCommit:"da3c0bea319958d6f3bc9835824c507f446faa7a",
    download:{url:oldURL,bytes:210775729,sha256:"61942f9e386c8d5ffbeda558534efaecf6dde52e3ece6d4175a1b85db5699968"}};
  assert(qualifiedRelease(original));
  for (const change of [
    {releaseURL:oldTag}, {sourceCommit:original.sourceCommit}, {build:149},
    {download:{...manifest.download,url:oldURL}}, {download:original.download},
    {build:152,verification:{...manifest.verification,realScreenshotAttachment:true},
     releaseURL:oldTag,download:{...manifest.download,url:oldURL.replace("-149-","-152-")}}
  ]) assert.equal(qualifiedRelease({...manifest,...change}), null);
  console.log("PASS: independent 149 and 151 downloads and rejection of mixed tags");
}
