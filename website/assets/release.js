// Public downloads come only from this product's qualified, explicit release.
// The shared repository's /latest release may belong to standalone LyricTile.
const repository = "https://github.com/haohongfei2001-png/nearpane";
const requiredChecks = ["signed", "notarized", "gatekeeper", "cleanInstall", "realMusicPlayback", "realScreenshotAttachment"];
// One owner-approved release scope, limited to the frozen 0.0.12 artifact.
// Do not represent deferred business acceptance as a full-gate PASS.
function updateQualified012(value) {
  return value.version === "0.0.12" && value.build === 132 &&
    value.sourceCommit === "8d66e76e8fd306e0ab379a396dff234b88815670" &&
    value.acceptanceScope?.result === "GO_UPDATE_QUALIFIED" &&
    typeof value.acceptanceScope?.limitation === "string" &&
    value.acceptanceScope.limitation.trim().length > 0 &&
    ["signed", "notarized", "gatekeeper", "cleanInstall", "automaticUpdate",
     "updateDataPreservation"].every(key => value.verification?.[key] === true);
}


// The 141 owner-directed publication covers installation and migration.
// Pin the immutable source and DMG. Untested interactions remain explicit.
function updateQualified020(value) {
  return value.version === "0.0.20" && value.build === 141 &&
    value.sourceCommit === "8d70b9f5cd4596e24b132b10025a7959ce36a592" &&
    value.download?.bytes === 152197673 &&
    value.download?.sha256 === "4d10f1a8af200fb25d7e5cbee35cadda34a7089c9c1147cbc6a4a7eb7a9578a5" &&
    value.acceptanceScope?.result === "GO_UPDATE_QUALIFIED" &&
    value.acceptanceScope?.fullProductAcceptance === "INCOMPLETE" &&
    typeof value.acceptanceScope?.limitation === "string" &&
    value.acceptanceScope.limitation.trim().length > 0 &&
    ["signed", "notarized", "gatekeeper", "cleanInstall", "automaticUpdate",
     "updateDataPreservation", "updateFailureRecovery", "realMusicPlayback"].every(
      key => value.verification?.[key] === true);
}

function updateQualified021(value) {
  return value.version === "0.0.21" && value.build === 143 &&
    value.sourceCommit === "5ecb8d326ba75dd38e5a5fded5836beb21ffce99" &&
    value.minimumMacOS === "26.0" &&
    value.download?.bytes === 209419162 &&
    value.download?.sha256 === "d9111441c5093799da30a74c87bf56ffa8fe1aa470af2d91b5d27ca2e584d111" &&
    value.acceptanceScope?.result === "GO_UPDATE_QUALIFIED" &&
    value.acceptanceScope?.fullProductAcceptance === "INCOMPLETE" &&
    typeof value.acceptanceScope?.limitation === "string" &&
    value.acceptanceScope.limitation.trim().length > 0 &&
    ["signed", "notarized", "gatekeeper", "cleanInstall", "combinedInstallRestart",
     "automaticUpdate", "updateDataPreservation", "updateFailureRecovery",
     "outgoingUpdate"].every(key => value.verification?.[key] === true);
}

const scopedDownloads = [
  { version: "0.0.22", build: 145, source: "c4e072a1e3e29460c840c0157d0ecb43e63fedf4", bytes: 209772585, sha256: "1d3c6798034690065a941be17630b673e4d3cff9595601e77c5f00eb78975f6c" },
  { version: "0.0.23", build: 147, source: "f4367346a46922f7f3a110ff86d48797f13732e1", bytes: 210947254, sha256: "7260b521b5bf866f185e280b52c0009ff771a19f64bfa021a7dea4c718490135" },
  { version: "0.0.24", build: 149, source: "da3c0bea319958d6f3bc9835824c507f446faa7a", bytes: 210775729, sha256: "61942f9e386c8d5ffbeda558534efaecf6dde52e3ece6d4175a1b85db5699968" },
  { version: "0.0.24", build: 151, source: "4cd22b35b23f231b460cf4ced467a466ce5c5d90", bytes: 210952180, sha256: "c21086aff12cf95eb4d38e00b8dea4c40dcd83d19f8571327eed6a3046fa69fd", tag: "nearpane-v0.0.24-b151" }
];

function matchesScopedDownload(value, pin) {
  return value.version === pin.version && value.build === pin.build &&
    value.sourceCommit === pin.source && value.minimumMacOS === "26.0" &&
    value.download?.bytes === pin.bytes && value.download?.sha256 === pin.sha256 &&
    value.verification?.realScreenshotAttachment === false &&
    value.acceptanceScope?.result === "GO_UPDATE_QUALIFIED" &&
    value.acceptanceScope?.fullProductAcceptance === "INCOMPLETE" &&
    typeof value.acceptanceScope?.limitation === "string" &&
    value.acceptanceScope.limitation.trim().length > 0 &&
    ["signed", "notarized", "gatekeeper", "cleanInstall", "combinedInstallRestart",
     "automaticUpdate", "updateDataPreservation", "updateFailureRecovery",
     "outgoingUpdate", "realMusicPlayback"].every(key => value.verification?.[key] === true);
}

export function qualifiedRelease(value) {
  if (!value || value.schemaVersion !== 1 || value.product !== "Nearpane" || !["READY_FOR_PUBLIC_READBACK", "GO"].includes(value.status)) return null;
  if (!/^\d+\.\d+\.\d+$/.test(value.version || "") || !Number.isSafeInteger(value.build) || value.build < 100) return null;
  if (value.architecture !== "arm64" || !/^\d+\.\d+(?:\.\d+)?$/.test(value.minimumMacOS || "")) return null;
  if (!/^[a-f\d]{40}$/.test(value.sourceCommit || "") || !Number.isFinite(Date.parse(value.publishedAt || ""))) return null;
  const pin = scopedDownloads.find(item => item.build === value.build);
  if (pin) {
    if (!matchesScopedDownload(value, pin)) return null;
  } else if (scopedDownloads.some(item => item.version === value.version)) {
    return null;
  } else if (value.version === "0.0.21" || value.build === 143) {
    if (!updateQualified021(value)) return null;
  } else if (value.version === "0.0.20" && value.build === 141) {
    if (!updateQualified020(value)) return null;
  } else if (!requiredChecks.every(name => value.verification?.[name] === true) && !updateQualified012(value)) return null;
  const tag = pin?.tag ?? `nearpane-v${value.version}`;
  if (value.releaseURL !== `${repository}/releases/tag/${tag}`) return null;
  const asset = value.download;
  if (!asset || !Number.isSafeInteger(asset.bytes) || asset.bytes < 1 || !/^[a-f\d]{64}$/.test(asset.sha256 || "")) return null;
  let url;
  try { url = new URL(asset.url); } catch { return null; }
  const prefix = `/haohongfei2001-png/nearpane/releases/download/${tag}/`;
  if (url.origin !== "https://github.com" || url.username || url.password || url.search || url.hash || !url.pathname.startsWith(prefix)) return null;
  const filename = url.pathname.slice(prefix.length);
  if (filename !== `Nearpane-${value.version}-${value.build}-arm64.dmg`) return null;
  if (!value.compatibility || !["players", "browsers", "aiDestinations"].every(key => Array.isArray(value.compatibility[key]) && value.compatibility[key].length > 0 && value.compatibility[key].every(item => typeof item === "string" && item.trim().length > 0))) return null;
  return { ...value, download: { ...asset, url: url.href, filename } };
}

export function displayRelease(release, document) {
  const isFinal = release.status === "GO";
  const text = (selector, content) => document.querySelectorAll(selector).forEach(node => { node.textContent = content; });
  text("[data-release-status]", `Nearpane ${release.version} · ${isFinal ? "正式发行" : "发布验证中"}`);
  text("[data-release-compatibility]", `Apple 芯片 Mac · macOS ${release.minimumMacOS} 或更新版本`);
  text("[data-download-label]", `下载 Nearpane ${release.version}`);
  text("[data-release-preinstalled]", "音乐板已随 Nearpane 预装，无需另外下载。");
  text("[data-download-faq]", isFinal
    ? `可以。Nearpane ${release.version} 已正式发行，适用于 Apple 芯片 Mac、macOS ${release.minimumMacOS} 或更新版本。请通过本页下载按钮获取正式安装包，校验信息见发行说明。`
    : `下载入口已开放。Nearpane ${release.version} 正在进行发布验证。适用于 Apple 芯片 Mac、macOS ${release.minimumMacOS} 或更新版本。请通过本页下载按钮获取安装包，校验信息见发行说明。`);
  document.querySelectorAll("[data-download-link]").forEach(link => {
    link.href = release.download.url;
    link.removeAttribute("target");
    link.setAttribute("aria-label", `下载 Nearpane ${release.version}，Apple 芯片 Mac 安装包`);
  });
  document.querySelectorAll("[data-release-url]").forEach(link => {
    link.href = release.releaseURL;
    link.textContent = isFinal ? "打开本产品的正式 GitHub Release ↗" : "查看本次发布的 GitHub Release ↗";
  });
  text("[data-release-build]", String(release.build));
  text("[data-release-sha256]", release.download.sha256);
  text("[data-release-bytes]", `${release.download.bytes.toLocaleString("zh-CN")} 字节`);
  text("[data-release-filename]", release.download.filename);
  text("[data-release-date]", new Date(release.publishedAt).toLocaleDateString("zh-CN", { timeZone: "Asia/Shanghai" }));
  text("[data-release-source]", release.sourceCommit);
  for (const key of ["players", "browsers", "aiDestinations"]) text(`[data-release-${key}]`, release.compatibility[key].join("、"));
  document.querySelectorAll("[data-release-only]").forEach(node => { node.hidden = false; });
  // This existing release-notes paragraph claims completed release acceptance.
  document.querySelectorAll(".document-notice [data-release-only]").forEach(node => { node.hidden = !isFinal; });
  if (scopedDownloads.some(pin => matchesScopedDownload(release, pin))) {
    text("[data-release-acceptance]", "已验证安装、重启、双向升级和中断恢复。完整产品验收尚未完成。");
  }
  if (updateQualified021(release)) text("[data-release-acceptance]", "本版已验证安装、重启、升级和中断恢复。其他使用场景见下方验证范围与已知问题。");
  if (updateQualified020(release)) text("[data-release-acceptance]", "本版已验证签名、公证、安装、升级和故障后重试。见下方验证范围与已知问题。");
  if (updateQualified012(release)) text("[data-release-acceptance]", "本版已验证签名、公证、安装与更新；其余已知问题见发行说明。");
  document.querySelectorAll("[data-hold-only]").forEach(node => { node.hidden = true; });
}

if (typeof document !== "undefined") {
  fetch(new URL("../release.json", import.meta.url), { cache: "no-cache" })
    .then(response => response.ok ? response.json() : null)
    .then(value => { const release = qualifiedRelease(value); if (release) displayRelease(release, document); })
    .catch(() => { /* Preserve the static, truthful HOLD state on network or manifest errors. */ });
}
