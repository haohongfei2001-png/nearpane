"use client";
import { useState } from "react";
import { ArrowDown, ArrowRight, ArrowUpRight, Check, Command, FileText, CheckCheck, CalendarDays, Sparkles, Clock3, CloudSun, Maximize2, Monitor, Layers } from "lucide-react";
import { ProductDemo, VoiceDetail, CaptureDetail, FlowDemoProvider, type ModuleId } from "./components/product-demo";
import { MusicSection, NotebookSection } from "./boards";
import { AvailableModules, Questions } from "./information";
const REPO = "https://github.com/haohongfei2001-png/nearpane";

function Download({ header = false }: { header?: boolean }) {
  return <a className={header ? "header-cta" : "button button-primary"} href={header ? "#download" : "release-notes.html"} data-download-link="">
    <span data-download-label="">查看下载与更新</span><ArrowUpRight size={header ? 16 : 17} />
  </a>;
}
const modules: { id: ModuleId; name: string; detail: string; icon: typeof FileText }[] = [
  { id: "notes", name: "便签", detail: "先留住想法", icon: FileText },
  { id: "tasks", name: "待办", detail: "看见下一步", icon: CheckCheck },
  { id: "calendar", name: "日历", detail: "规划中", icon: CalendarDays },
  { id: "ai", name: "AI 助手", detail: "规划中", icon: Sparkles },
  { id: "clock", name: "时钟", detail: "规划中", icon: Clock3 },
  { id: "weather", name: "天气", detail: "规划中", icon: CloudSun },
];
const workspaces = ["并排阅读", "分区工作", "非对称布局", "重叠窗口"];
function Brand({ large = false }: { large?: boolean }) {
  return <span className={large ? "brand brand-large" : "brand"}>nearpane<span className="brand-edge" aria-hidden="true" /></span>;
}
function SectionLabel({ number, children }: { number: string; children: React.ReactNode }) {
  return <div className="section-label"><span>{number}</span><span className="label-rule" /><span>{children}</span></div>;
}
export default function Home() {
  const [workspace, setWorkspace] = useState(0);
  const [mode, setMode] = useState<"native" | "virtual">("native");
  const [chosenModules, setChosenModules] = useState<ModuleId[]>(["notes", "tasks"]);
  const toggleModule = (id: ModuleId) => setChosenModules(previous => previous.includes(id) ? previous.filter(item => item !== id) : [...previous, id]);
  return <>
    <a className="skip-link" href="#main">跳到正文</a>
    <header className="site-header"><div className="nav-inner">
      <a href="#top" className="brand-link" aria-label="Nearpane 首页"><Brand /></a>
      <nav className="main-nav" aria-label="主导航">
        <a href="#music">音乐板</a><a href="#spaces">桌面与窗口</a><a href="#capture">表达与取用</a><a href="#notebook">记事本</a><a href="#custom">你的组合</a>
      </nav>
      <Download header />
    </div></header>
    <main id="main">
      <section className="hero" aria-labelledby="hero-title"><div className="hero-inner">
        <div className="hero-copy">
          <div className="hero-eyebrow"><Command size={13} /><span>为 Mac 而造的常驻桌面交互层</span></div>
          <h1 id="hero-title">整个桌面。<br />一侧掌握<span className="accent-stop">。</span></h1>
          <p className="hero-description">记下想法，取用截图和文件。<br />正在听的歌、要做的事，也在这一侧。</p>
          <div className="hero-actions"><a href="#music" className="button button-primary">看看它如何工作<ArrowDown size={18} /></a><span className="availability release-status"><span /><span data-release-status="">当前版本与下载状态见发行说明</span></span></div>
          <div className="hero-note"><span className="hero-note-line" /><p>窗口在变。<br /><strong>这一侧，一直在。</strong></p></div>
        </div>
        <div className="hero-visual"><div className="hero-product-frame"><ProductDemo view="hero" /></div><div className="product-caption"><span><i />空间与语音示意 · 空间调度尚未开放</span><a href="#spaces">查看完整桌面<Maximize2 size={13} /></a></div></div>
      </div><div className="hero-baseline"><span>你的空间 · 你的窗口 · 你的工作方式</span><span>NEARPANE / FOR YOUR MAC</span></div></section>

      <MusicSection />

      <section className="desktop-section" id="spaces" aria-labelledby="desktop-title"><div className="section-container">
        <SectionLabel number="02">桌面与窗口 · 开发预览</SectionLabel>
        <div className="section-heading desktop-heading"><h2 id="desktop-title">一眼看全。<br />一步回到。</h2><div className="section-description"><p>每个空间，都是你真实桌面的缩影。<br />窗口怎样摆放，就怎样呈现。<br />点中想要的那一扇，接着工作。</p><span className="interaction-hint"><span className="hint-dot" />试试右侧缩略图中的窗口</span></div></div>
        <div className="desktop-experience">
          <div className="experience-topline"><span><span className="live-dot" />交互预览</span><div className="experience-mode-switch" role="group" aria-label="预览空间模式"><button aria-pressed={mode === "native"} onClick={() => setMode("native")}><Monitor size={12} />macOS Spaces</button><button aria-pressed={mode === "virtual"} onClick={() => setMode("virtual")}><Layers size={12} />Nearpane Workspaces</button></div><span>{String(workspace + 1).padStart(2, "0")} / 04</span></div>
          <div className="full-desktop-frame"><ProductDemo view="full" workspace={workspace} onWorkspaceChange={setWorkspace} mode={mode} /></div>
          <div className="experience-footer"><div className="workspace-controls" role="group" aria-label="选择示例空间">{workspaces.map((label, index) => <button key={label} aria-pressed={workspace === index} onClick={() => setWorkspace(index)}><span>{String(index + 1).padStart(2, "0")}</span>{label}</button>)}</div><span className="scale-note">同一布局，同一比例。</span></div>
        </div>
        <div className="workspace-modes">
          <div className="mode-heading"><span className="minor-label">TWO WAYS. ONE NEARPANE.</span><h3>熟悉的空间，<br />或自己的工作区。</h3></div>
          <div className="mode-content"><span className="current-mode-label">当前示例<span>{mode === "native" ? "原生 Spaces" : "Nearpane Workspaces"}</span></span>
            <div className="mode-description" aria-live="polite"><h4>{mode === "native" ? "沿用 macOS，顺着你的习惯。" : "由 Nearpane，组织你的工作现场。"}</h4><p>{mode === "native" ? "保留现有的系统空间。Nearpane 把它们和其中的窗口带到眼前，提供直接的查看与切换入口。" : "选择 Nearpane 管理的逻辑工作区，按窗口归属与保存的布局切换。语音、截图与常驻工具仍在同一侧。"}</p></div>
            <div className="mode-footnote"><span />Spaces 模块正在开发中，当前正式版尚未开放。</div>
          </div>
        </div>
      </div></section>

      <section className="flow-section" id="capture" aria-labelledby="flow-title"><div className="section-container">
        <SectionLabel number="03">表达与取用</SectionLabel><div className="flow-intro"><h2 id="flow-title">一句话，一张图。<br />接着做。</h2><p>说出想法，选好素材。<br />接着完成同一份草稿。</p></div>
        <FlowDemoProvider>
        <div className="feature-row voice-row">
          <div className="feature-copy"><span className="feature-brand">SAYTILE<span>连续语音输入 · 点按收音</span></span><h3>想到哪儿，<br />说到哪儿。</h3><p>自然开口，文字持续出现。停下来想一想，它就安静待命。再次开口，接着同一份文字。</p><div className="feature-fact"><span className="small-edge" /><span>说完一段，回听原音。<br />随时编辑，一键复制。</span></div></div>
          <div className="feature-stage voice-stage"><VoiceDetail /><div className="stage-caption">网页示例使用预设文字，不会打开麦克风</div></div>
        </div>
        <div className="feature-row capture-row">
          <div className="feature-stage capture-stage"><CaptureDetail /><div className="stage-caption">网页交互示意 · 正式版点相机直接截图</div></div>
          <div className="feature-copy"><span className="feature-brand">RIFTLET<span>截图板 · 随应用预装</span></span><h3>看见，截下。<br />点一下，取用。</h3><p>点相机拍下窗口，也可以切到区域或全屏。截图先留在侧栏，向下滚动就能翻到之前的画面。用 Chrome 或 Edge 打开 ChatGPT，点一下截图，附到当前草稿。</p><div className="feature-fact"><span className="small-edge" /><span>保留原图比例。<br />何时发送，仍由你决定。</span></div></div>
        </div>
        </FlowDemoProvider>
      </div></section>

      <NotebookSection />

      <section className="modules-section" id="custom" aria-labelledby="modules-title"><div className="section-container modules-inner">
        <div className="modules-copy"><SectionLabel number="05">你的组合</SectionLabel><h2 id="modules-title">只留下，<br />对你有用的。</h2><p className="modules-description">从音乐和记事本开始。<br />再把常用的工具放到顺手的位置。<br /><a href="#available">查看正式版的五个模块</a></p>
          <div className="module-picker" role="group" aria-label="选择常驻模块">{modules.map(({ id, name, detail, icon: Icon }) => <button key={id} aria-pressed={chosenModules.includes(id)} onClick={() => toggleModule(id)}><span className="module-icon"><Icon size={21} strokeWidth={1.6} /></span><span className="module-name">{name}<small>{detail}</small></span><span className="module-check">{chosenModules.includes(id) && <Check size={12} strokeWidth={2.6} />}</span></button>)}</div>
          <p className="module-instruction"><ArrowRight size={15} />组合预览含规划中的工具。选好后，点侧栏图标试用。</p><div className="module-principle"><span>独立启用</span><i /><span>各自配置</span><i /><span>核心布局不变</span></div>
        </div>
        <div className="modules-visual"><div className="modules-product-frame"><ProductDemo view="modules" modules={chosenModules} mode={mode} /></div><div className="product-caption"><span><i />你的选择，出现在同一条侧栏</span><span>{chosenModules.length} 个模块已选</span></div></div>
      </div><AvailableModules /></section>

      <section id="download" className="closing-section" aria-labelledby="closing-title"><div className="section-container">
        <div className="closing-top"><div className="closing-symbol" aria-hidden="true"><span /><span /></div><span>A LITTLE CLOSER TO EVERYTHING.</span></div>
        <div className="closing-main"><h2 id="closing-title">在你工作的地方，<br />随时可用。</h2><div className="closing-action">
          <Download />
          <p><span data-release-status="">当前版本与下载状态见发行说明</span><br /><span data-release-compatibility="">Apple 芯片 Mac · macOS 26 或更新版本</span></p>
        </div></div>
        <div className="release-note"><span className="release-label"><span />macOS</span><p>打开下载的磁盘映像，将 Nearpane 拖入“应用程序”。已安装的用户可在菜单栏检查更新。</p><a href="release-notes.html">发行说明与校验信息<ArrowUpRight size={14} /></a></div>
        <Questions />
      </div></section>
    </main>
    <footer className="site-footer"><div className="footer-wordmark"><Brand large /></div><div className="footer-bottom"><span>© 2026 Nearpane · HOLDSNOW</span><nav className="support" aria-label="服务与支持">
      <a href="help.html">使用帮助</a><a href="release-notes.html">发行说明</a><a href="privacy.html">隐私</a><a href="credits.html">许可与致谢</a>
    </nav><a href={REPO} target="_blank" rel="noreferrer">GitHub<ArrowUpRight size={14} /></a></div></footer>
  </>;
}
