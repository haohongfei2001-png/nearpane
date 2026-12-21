"use client";

import { createContext, memo, useCallback, useContext, useEffect, useId, useMemo, useRef, useState, type CSSProperties, type ReactNode } from "react";
import {
  AppWindow, ArrowUp, ArrowUpRight, Check, CheckCheck, ChevronRight,
  Clipboard, Clock3, CloudSun, Copy, FileText, Frame, CalendarDays,
  Maximize, Monitor, Play, Plus, ScanLine, Search, Sparkles, X,
} from "lucide-react";
import "./product-demo.css";

export type ModuleId = "notes" | "tasks" | "calendar" | "ai" | "clock" | "weather";
type VoiceState = "paused" | "ready" | "listening";
type ShotKind = "chart" | "paper" | "code";
type Shot = { id: number; kind: ShotKind; status?: "attaching" | "failed" };
type WindowKind = "research" | "draft" | "code" | "design" | "notes";
type WindowInfo = { id: string; kind: WindowKind; title: string; x: number; y: number; w: number; h: number; z: number };
type SceneInfo = { name: string; windows: WindowInfo[]; initialFront: string };
type Attachments = Record<string, Shot[]>;
type ModuleState = { note: string; tasks: boolean[]; question: string; asked: boolean };
const EMPTY_SHOTS: Shot[] = [];
type FlowContextValue = { copiedText: string | null; recordCopiedText: (text: string) => void };
const FlowDemoContext = createContext<FlowContextValue | null>(null);
export function FlowDemoProvider({ children }: { children: ReactNode }) {
  const [copiedText, setCopiedText] = useState<string | null>(null);
  const recordCopiedText = useCallback((text: string) => setCopiedText(text), []);
  const value = useMemo(() => ({ copiedText, recordCopiedText }), [copiedText, recordCopiedText]);
  return <FlowDemoContext.Provider value={value}>{children}</FlowDemoContext.Provider>;
}
type VoiceController = ReturnType<typeof useVoice>;

const SCREEN_W = 1920;
const SCREEN_H = 1080;
const PREVIEW_W = 220;
const INITIAL_TEXT = "先把这次的结果留下来。\n接下来，对照图像，看看不同参数下的变化。";
const SPEECH_SAMPLES = [
  "这里的变化比预想的更明显。把这一点记下来，等会儿再和上一组结果比较。",
  "先把最重要的部分说清楚，再补充细节。这样读起来也会更自然。",
  "这张图也放进草稿。接下来回到设计稿，继续刚才的工作。",
];

const SCENES: SceneInfo[] = [
  { name: "研究与讨论", initialFront: "research-draft", windows: [
    { id: "research-paper", kind: "research", title: "研究笔记 · 计算与观察", x: 28, y: 52, w: 804, h: 994, z: 1 },
    { id: "research-draft", kind: "draft", title: "讨论 · 当前草稿", x: 850, y: 52, w: 804, h: 994, z: 2 },
  ] },
  { name: "代码与资料", initialFront: "code-editor", windows: [
    { id: "code-editor", kind: "code", title: "Workspace.swift", x: 1120, y: 52, w: 528, h: 994, z: 3 },
    { id: "code-reference", kind: "research", title: "实现笔记", x: 28, y: 52, w: 528, h: 994, z: 1 },
    { id: "code-draft", kind: "draft", title: "实现讨论 · 当前草稿", x: 574, y: 52, w: 528, h: 994, z: 2 },
  ] },
  { name: "设计与评审", initialFront: "design-canvas", windows: [
    { id: "design-canvas", kind: "design", title: "界面研究 · Design", x: 556, y: 52, w: 1092, h: 994, z: 2 },
    { id: "design-draft", kind: "draft", title: "设计评审 · 当前草稿", x: 28, y: 52, w: 510, h: 994, z: 1 },
  ] },
  { name: "想法与记录", initialFront: "note-front", windows: [
    { id: "note-back", kind: "notes", title: "便签 · 项目记录", x: 24, y: 66, w: 1872, h: 922, z: 1 },
    { id: "note-front", kind: "notes", title: "便签 · 一个新的想法", x: 470, y: 270, w: 1130, h: 720, z: 2 },
  ] },
];

const MODULES: Record<ModuleId, { label: string; Icon: typeof FileText; summary: string }> = {
  notes: { label: "便签", Icon: FileText, summary: "先把想法留下来" },
  tasks: { label: "待办", Icon: CheckCheck, summary: "下一步：整理这次的观察" },
  calendar: { label: "日历", Icon: CalendarDays, summary: "14:30 · 项目讨论" },
  ai: { label: "AI 助手", Icon: Sparkles, summary: "从一个问题开始" },
  clock: { label: "时钟", Icon: Clock3, summary: "09:41 · 北京" },
  weather: { label: "天气", Icon: CloudSun, summary: "18° · 多云" },
};

async function copyTextToClipboard(text: string) {
  if (navigator.clipboard?.writeText) {
    try { await navigator.clipboard.writeText(text); return; } catch { /* Fall back for embedded previews. */ }
  }
  const previousFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const field = document.createElement("textarea");
  field.value = text;
  field.setAttribute("readonly", "");
  field.style.cssText = "position:fixed;left:-9999px;top:0;opacity:0";
  document.body.appendChild(field);
  field.select();
  let copied = false;
  try { copied = document.execCommand("copy"); }
  finally { field.remove(); previousFocus?.focus({ preventScroll: true }); }
  if (!copied) throw new Error("Copy unavailable");
}

function useVoice(onCopied?: (text: string) => void) {
  const [state, setState] = useState<VoiceState>("ready");
  const [text, setText] = useState(INITIAL_TEXT);
  const [copied, setCopied] = useState(false);
  const [notice, setNotice] = useState("");
  const textRef = useRef(text);
  const timer = useRef<ReturnType<typeof setInterval> | null>(null);
  const copyTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const sampleIndex = useRef(0);
  const stop = useCallback(() => {
    if (timer.current) clearInterval(timer.current);
    timer.current = null;
  }, []);
  useEffect(() => { textRef.current = text; }, [text]);
  useEffect(() => () => { stop(); if (copyTimer.current) clearTimeout(copyTimer.current); }, [stop]);
  const edit = (value: string) => { stop(); if (state === "listening") setState("ready"); textRef.current = value; setText(value); setCopied(false); };
  const toggle = () => { stop(); setState(current => current === "paused" ? "ready" : "paused"); };
  const simulate = () => {
    if (state === "listening") { stop(); setState("ready"); return; }
    stop();
    const before = textRef.current.trimEnd();
    const sentence = SPEECH_SAMPLES[sampleIndex.current++ % SPEECH_SAMPLES.length];
    const prefix = before ? `${before}\n` : "";
    setState("listening"); setCopied(false); let pos = 0;
    timer.current = setInterval(() => {
      pos += 1;
      const next = prefix + sentence.slice(0, pos);
      textRef.current = next; setText(next);
      if (pos >= sentence.length) { stop(); setState("ready"); setNotice("示例话语结束，回到待命；已有文字继续保留。"); }
    }, 75);
  };
  const copy = async () => {
    const copiedText = textRef.current;
    try {
      await copyTextToClipboard(copiedText);
      setCopied(true); setNotice("已复制这份文字。"); onCopied?.(copiedText);
      if (copyTimer.current) clearTimeout(copyTimer.current);
      copyTimer.current = setTimeout(() => setCopied(false), 2000);
    } catch { setNotice("请选中文字后复制。"); }
  };
  return { state, text, copied, notice, edit, toggle, simulate, copy };
}

function VoicePanel({ voice }: { voice: VoiceController }) {
  const editor = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = editor.current;
    if (!el || el.textContent === voice.text) return;
    if (document.activeElement === el && voice.state !== "listening") return;
    el.textContent = voice.text;
    if (voice.state === "listening") el.scrollTop = el.scrollHeight;
  }, [voice.text, voice.state]);
  return <section className={`np-voice np-voice-${voice.state}`} aria-label="连续语音文字流">
    <div ref={editor} className="np-voice-text" contentEditable suppressContentEditableWarning role="textbox" aria-multiline="true" aria-label="可编辑的示例文字" spellCheck={false} onInput={event => voice.edit(event.currentTarget.innerText)} />
    <div className="np-voice-controls">
      <button className={`np-copy ${voice.copied ? "np-copy-done" : ""}`} title="复制文字" aria-label="复制当前文字" onClick={() => void voice.copy()}>{voice.copied ? <Check /> : <Copy />}</button>
      <button className="np-state-button" title={voice.state === "paused" ? "开始待命" : "暂停"} aria-label={voice.state === "paused" ? "暂停中，点击进入待命" : voice.state === "ready" ? "待命中，点击暂停" : "正在播放示例话语，点击暂停"} onClick={voice.toggle}>
        {voice.state === "paused" ? <Play className="np-play-glyph" /> : voice.state === "ready" ? <span className="np-ready-glyph" /> : <span className="np-wave" aria-hidden="true">{[0, 1, 2, 3, 4].map(i => <i key={i} style={{ "--np-bar": i } as CSSProperties} />)}</span>}
      </button>
    </div>
  </section>;
}

function ResearchChart({ compact = false }: { compact?: boolean }) {
  const uid = useId().replace(/:/g, "");
  return <svg viewBox="0 0 640 340" className="np-chart" role="img" aria-label="示例计算曲线对照图">
    <defs><linearGradient id={`np-chart-fill-${uid}`} x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#9d9ce1" stopOpacity=".22" /><stop offset="1" stopColor="#9d9ce1" stopOpacity="0" /></linearGradient></defs>
    <rect width="640" height="340" fill="#fff" />
    {[65, 120, 175, 230, 285].map(y => <line key={y} x1="65" x2="605" y1={y} y2={y} stroke="#ebeaf0" />)}
    <path d="M65 285L65 36M65 285H605" fill="none" stroke="#b7bac5" strokeWidth="1.5" />
    <path d="M65 260C147 248 186 219 250 211S350 168 405 139S515 95 605 51V285H65Z" fill={`url(#np-chart-fill-${uid})`} />
    <path d="M65 260C147 248 186 219 250 211S350 168 405 139S515 95 605 51" fill="none" stroke="#8d80d6" strokeWidth="4" strokeLinecap="round" />
    <path d="M65 263C147 254 186 229 250 222S350 184 405 160S515 127 605 84" fill="none" stroke="#8e9faa" strokeWidth="3" strokeDasharray="8 8" />
    {[[65, 260], [170, 230], [280, 199], [390, 147], [500, 99], [605, 51]].map(([cx, cy]) => <circle key={cx} cx={cx} cy={cy} r="4.5" fill="#fff" stroke="#8d80d6" strokeWidth="2" />)}
    {!compact && <g fill="#8c8d9b" fontFamily="system-ui,sans-serif" fontSize="15"><text x="35" y="290">0</text><text x="24" y="180">0.5</text><text x="24" y="70">1.0</text><text x="62" y="313">0</text><text x="232" y="313">5</text><text x="398" y="313">10</text><text x="572" y="313">15</text><text x="529" y="338">q² / GeV²</text><text x="65" y="25">F(q²)</text></g>}
  </svg>;
}

function ShotImage({ kind }: { kind: ShotKind }) {
  if (kind === "chart") return <div className="np-shot-art np-shot-chart"><ResearchChart /></div>;
  if (kind === "paper") return <div className="np-shot-art np-shot-paper"><svg viewBox="0 0 280 430" role="img" aria-label="竖版研究笔记示例截图"><rect x="1" y="1" width="278" height="428" rx="3" fill="#fff" stroke="#e0e0e8" /><g fontFamily="system-ui,sans-serif"><text x="28" y="43" fontSize="10" fill="#a0a0af">RESEARCH NOTES / 02</text><text x="28" y="77" fontSize="19" fill="#31313e">计算与观察</text><text x="28" y="103" fontSize="10" fill="#9d9eac">保留过程，也保留新的问题。</text></g><path d="M28 127H251" stroke="#e5e5ed" />{[151, 166, 181, 225, 240, 255, 299, 314, 329, 344].map((y, i) => <rect key={y} x="28" y={y} width={i % 3 === 2 ? 155 : 219} height="4" rx="2" fill={i < 3 ? "#a7a7b5" : "#d3d3de"} />)}<rect x="28" y="366" width="219" height="37" rx="5" fill="#f2effa" /><path d="M40 382H225M40 391H174" stroke="#b6aecb" strokeWidth="3" /></svg></div>;
  return <div className="np-shot-art np-shot-code"><svg viewBox="0 0 600 360" role="img" aria-label="代码片段示例截图"><rect width="600" height="360" rx="5" fill="#252738" /><g fontFamily="ui-monospace,monospace" fontSize="17"><text x="28" y="43" fill="#b8b2e7">func activate(_ target: Window) {'{'}</text><text x="48" y="79" fill="#7f96aa">guard target.isAvailable else {'{'} return {'}'}</text><text x="48" y="115" fill="#ddd9ec">let snapshot = desktop.current</text><text x="48" y="151" fill="#ddd9ec">let frame = snapshot.frame(for: target)</text><text x="48" y="207" fill="#adcaad">// Preserve the place you were working.</text><text x="48" y="243" fill="#c3b3e9">await target.bringToFront()</text><text x="48" y="279" fill="#ddd9ec">selection.update(target, frame)</text><text x="28" y="323" fill="#b8b2e7">{'}'}</text></g></svg></div>;
}

function CaptureTray({ shots, setShots, onAttach, onNotice }: { shots: Shot[]; setShots: (update: (shots: Shot[]) => Shot[]) => void; onAttach: (shot: Shot) => void; onNotice: (message: string) => void }) {
  const [expanded, setExpanded] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const scroll = useRef<HTMLDivElement>(null);
  const counter = useRef(10);
  useEffect(() => {
    if (!expanded) return;
    const outside = (event: PointerEvent) => { if (!root.current?.contains(event.target as Node)) setExpanded(false); };
    const key = (event: KeyboardEvent) => { if (event.key === "Escape") setExpanded(false); };
    document.addEventListener("pointerdown", outside); document.addEventListener("keydown", key);
    return () => { document.removeEventListener("pointerdown", outside); document.removeEventListener("keydown", key); };
  }, [expanded]);
  const capture = (kind: number) => {
    const shot: Shot = { id: ++counter.current, kind: (["chart", "paper", "code", "chart"] as ShotKind[])[kind] };
    setShots(current => [shot, ...current]);
    if (scroll.current) scroll.current.scrollTop = 0;
    onNotice("已加入一张示例截图。菜单保持展开，其他截图仍在队列里。");
  };
  const oneRow = shots.length <= 1;
  const modes = [{ label: "区域截图示例", Icon: Frame }, { label: "窗口截图示例", Icon: AppWindow }, { label: "全屏截图示例", Icon: Monitor }, { label: "系统截图示例", Icon: ScanLine }];
  return <div ref={root} className={`np-capture ${expanded ? "np-capture-expanded" : ""} ${oneRow ? "np-capture-one" : ""}`} aria-label="截图暂存托盘">
    {(shots.length > 0 || !expanded) && <div ref={scroll} className="np-capture-scroll"><div className="np-capture-grid">
      {shots.map((shot, index) => <button key={shot.id} className={`np-shot ${shot.status ? `np-shot-${shot.status}` : ""}`} title={shot.status === "failed" ? "未附加，请先点选当前空间的草稿窗口" : "附加到当前草稿"} aria-label={`附加截图 ${index + 1}${shot.status === "failed" ? "，上次未附加" : ""}`} disabled={shot.status === "attaching"} onClick={() => onAttach(shot)}><ShotImage kind={shot.kind} /><span className="np-shot-number">{String(index + 1).padStart(2, "0")}</span>{shot.status === "failed" && <span className="np-shot-failure">!</span>}</button>)}
      {!expanded && <button className="np-capture-entry" aria-label="展开四种截图方式" title="截图方式" onClick={() => setExpanded(true)}><ScanLine /></button>}
    </div></div>}
    {expanded && <div className="np-capture-menu" aria-label="截图方式，独占一整行">{modes.map(({ label, Icon }, index) => <button key={label} aria-label={label} title={label} onClick={() => capture(index)}><Icon /></button>)}</div>}
  </div>;
}

function Wallpaper() {
  return <svg className="np-wallpaper" viewBox="0 0 1920 1080" preserveAspectRatio="none" aria-hidden="true"><defs><linearGradient id="np-wallpaper-base" x1="0" y1="0" x2="1" y2="1"><stop stopColor="#e6dff5" /><stop offset=".53" stopColor="#bdcef3" /><stop offset="1" stopColor="#91afe9" /></linearGradient><linearGradient id="np-wallpaper-fold" x1="0" y1="0" x2=".65" y2="1"><stop stopColor="#f8f8fd" stopOpacity=".48" /><stop offset="1" stopColor="#c5d3f0" stopOpacity=".13" /></linearGradient></defs><rect width="1920" height="1080" fill="url(#np-wallpaper-base)" /><path d="M-120 720C400 530 1060 1070 2080 120V1140H-120Z" fill="url(#np-wallpaper-fold)" /><path d="M-120 720C400 530 1060 1070 2080 120" fill="none" stroke="#ffffff" strokeOpacity=".52" strokeWidth="2" /><path d="M1040-60C1300 210 1210 460 1960 440V-60Z" fill="#cdd8f5" opacity=".22" /></svg>;
}

const WindowContents = memo(function WindowContents({ win, attachments }: { win: WindowInfo; attachments: Shot[] }) {
  if (win.kind === "research") return <div className="np-research-content"><div className="np-document-sidebar"><span className="np-folder-title">研究记录</span><span className="np-folder-active">计算与观察</span><span>参数与约定</span><span>结果对照</span><span>待讨论的问题</span><span className="np-sidebar-bottom">个人工作记录</span></div><article className="np-research-paper"><span className="np-document-kicker">RESEARCH NOTES / 02</span><h2>从计算，到清楚的观察。</h2><p className="np-document-subtitle">保留过程，也保留新的问题。</p><div className="np-paper-line" /><p>先对照同一组输入，再理解结果如何随区间变化。把计算和解释放在一起，回到问题本身。</p><h3>形状与变化</h3><div className="np-equation">B → Kℓ⁺ℓ⁻</div><ResearchChart /><div className="np-chart-legend"><span><i />当前参数</span><span><i />对照参数</span><em>示例数据</em></div><h3>这一次的观察</h3><p>整体趋势保持一致。局部差异值得继续核对，先把原始结果与推导一并留下。</p><div className="np-paper-note"><span>下一步</span>对照不同参数，整理需要讨论的部分。</div></article></div>;
  if (win.kind === "draft") return <div className="np-draft-content"><div className="np-draft-top"><span>新对话</span><span>···</span></div><div className="np-conversation"><div className="np-user-message">这两组结果在高 q² 区间的差异更明显。接下来应该先核对哪些输入？</div><div className="np-answer"><span className="np-answer-mark"><Sparkles /></span><div><p>先固定同一组计算条件，再逐项对照参数。把原图和观察放在一起，能更清楚地回到变化出现的位置。</p><div className="np-discussion-figure"><ResearchChart compact /><span>形状因子 · 参数对照示例</span></div><div className="np-discussion-next"><span>接下来</span><p>保留原始结果，对照积分区间与参数设置。先整理已确定的变化，再把问题带到下一轮讨论。</p></div></div></div></div><div className="np-composer"><div className="np-attachments">{attachments.map(shot => <span className="np-attachment" key={shot.id}><ShotImage kind={shot.kind} /><span><Check /></span></span>)}</div><p>我注意到这里的变化更明显。先把图留下，再对照输入参数……</p><div className="np-composer-bottom"><Plus /><span className="np-send-visual"><ArrowUp /></span></div></div><div className="np-draft-foot">当前草稿 · 尚未发送</div></div>;
  if (win.kind === "code") return <div className="np-code-content"><div className="np-code-tabs"><span>Workspace.swift</span><span>Geometry.swift</span></div><div className="np-code-breadcrumb">Sources <ChevronRight /> Desktop <ChevronRight /> Workspace.swift</div><div className="np-code-lines">{[
    ["import AppKit", "purple"], ["", ""], ["struct WorkspaceSnapshot {", "purple"], ["  let id: WorkspaceID", "normal"], ["  let windows: [Window]", "normal"], ["  let display: Display", "normal"], ["}", "normal"], ["", ""], ["// Keep the original geometry.", "comment"], ["func preview(in bounds: CGRect) {", "purple"], ["  let scale = bounds.width", "normal"], ["    / display.frame.width", "normal"], ["", ""], ["  for window in windows {", "purple"], ["    let frame = window.frame", "normal"], ["    render(window, at: frame)", "normal"], ["  }", "normal"], ["}", "normal"], ["", ""], ["// One place. The same windows.", "comment"], ["func activate(_ window: Window) {", "purple"], ["  window.bringToFront()", "normal"], ["  selection.update(window)", "normal"], ["}", "normal"],
  ].map(([line, color], i) => <div key={i}><span>{i + 1}</span><code className={`np-code-${color}`}>{line || " "}</code></div>)}</div><div className="np-code-bottom"><span>main</span><span>Swift · UTF-8</span></div></div>;
  if (win.kind === "design") return <div className="np-design-content"><div className="np-design-toolbar"><span>界面研究 / 01</span><span>画布　　100%</span></div><div className="np-design-board"><div className="np-design-art"><span className="np-art-label">MAKE ROOM FOR AN IDEA.</span><h2>简单一点。<br />继续向前。</h2><div className="np-design-lines"><i /><i /><i /></div><span className="np-art-index">01 — FIRST PRINCIPLES</span></div><div className="np-design-inspector"><span>视觉笔记</span><div><i /><i /><i /></div><p>清楚的层级。<br />自然的关系。<br />恰好的留白。</p><small>少一点解释，<br />多一点直接。</small></div></div><div className="np-design-status"><span>界面探索</span><span>最近修改 · 刚刚</span></div></div>;
  return <div className="np-notes-content"><span className="np-notes-date">工作记录 / 随时补充</span><h2>{win.id === "note-front" ? "一个新的想法。" : "把过程留下来。"}</h2><p>好的想法常常出现在做事的中间。先记住，不急着把每句话都写完整。</p><div className="np-notes-rule" /><h3>这次想清楚了什么</h3><p>让内容和动作留在同一个地方。需要继续的时候，能直接回到原来的工作。</p><h3>接下来</h3><div className="np-note-check"><span><Check /></span>整理这次的观察</div><div className="np-note-check"><span />把新的问题带到下一轮讨论</div><p className="np-notes-muted">想法还在这里。下一句，随时接上。</p></div>;
});

const WorkspaceScene = memo(function WorkspaceScene({ index, front, attachments, mini = false, onActivate }: { index: number; front: string; attachments: Attachments; mini?: boolean; onActivate?: (id: string) => void }) {
  return <div className="np-workspace-scene" style={{ width: SCREEN_W, height: SCREEN_H }} inert={mini || undefined} aria-hidden={mini || undefined}>
    <Wallpaper />
    {SCENES[index].windows.map(win => <section key={win.id} className={`np-app-window np-window-${win.kind} ${front === win.id ? "np-window-front" : ""}`} style={{ left: win.x, top: win.y, width: win.w, height: win.h, zIndex: front === win.id ? 20 : win.z }} onPointerDown={mini ? undefined : () => onActivate?.(win.id)} aria-label={win.title}>
      <div className="np-window-chrome"><div className="np-traffic" aria-hidden="true"><i /><i /><i /></div><span>{win.title}</span><span className="np-chrome-actions"><Search /><span>···</span></span></div>
      <WindowContents win={win} attachments={attachments[win.id] || EMPTY_SHOTS} />
    </section>)}
  </div>;
});

function SpacePreview({ index, current, front, attachments, mode, onSelect, onWindow }: { index: number; current: boolean; front: string; attachments: Attachments; mode: "native" | "virtual"; onSelect: () => void; onWindow: (id: string) => void }) {
  const s = PREVIEW_W / SCREEN_W;
  return <div className={`np-space-row ${current ? "np-space-current" : ""}`}>
    <button className="np-space-background" aria-label={`切换到${mode === "native" ? "桌面" : "工作区"} ${index + 1}：${SCENES[index].name}`} aria-pressed={current} onClick={onSelect} />
    <div className="np-space-preview" style={{ width: PREVIEW_W, height: SCREEN_H * s }}>
      <div className="np-preview-scene" style={{ transform: `scale(${s})` }}><WorkspaceScene index={index} front={front} attachments={attachments} mini /></div>
      {SCENES[index].windows.map(win => <button key={win.id} className="np-window-hit" data-cue={index === 1 && win.id === "code-editor" ? "window" : undefined} style={{ left: win.x * s, top: win.y * s, width: win.w * s, height: win.h * s, zIndex: front === win.id ? 20 : win.z }} title={win.title} aria-label={`激活${mode === "native" ? "桌面" : "工作区"} ${index + 1} 的${win.title}`} onClick={() => onWindow(win.id)} />)}
    </div><span className="np-space-ordinal" aria-hidden="true">{String(index + 1).padStart(2, "0")}</span>
  </div>;
}

function ModuleOverlay({ module, onClose, data, onChange }: { module: ModuleId; onClose: () => void; data: ModuleState; onChange: (patch: Partial<ModuleState>) => void }) {
  const { note, tasks, question, asked } = data;
  const { label, Icon } = MODULES[module];
  return <section className="np-module-overlay" aria-label={`${label}展开内容`}><header><span><Icon />{label}</span><button aria-label={`收起${label}`} onClick={onClose}><X /></button></header>
    {module === "notes" ? <><textarea aria-label="编辑示例便签" value={note} onChange={event => onChange({ note: event.target.value })} /><span className="np-module-muted">当前演示内保留</span></> : module === "tasks" ? <div className="np-module-tasks">{["整理这次的观察", "留下原始计算结果", "准备下一轮讨论"].map((task, i) => <button key={task} className={tasks[i] ? "np-task-done" : ""} onClick={() => onChange({ tasks: tasks.map((v, n) => n === i ? !v : v) })}><span>{tasks[i] && <Check />}</span>{task}</button>)}</div> : module === "calendar" ? <div className="np-module-calendar"><span>周一</span><strong>09</strong><div><i /><span>14:30 — 15:00<b>项目讨论</b><small>示例日程</small></span></div></div> : module === "clock" ? <div className="np-module-clock"><strong>09:41</strong><span>北京 · 示例时间</span></div> : module === "weather" ? <div className="np-module-weather"><CloudSun /><strong>18°</strong><span>多云 · 示例天气</span></div> : <div className="np-module-ai"><p>从一个问题开始。</p><textarea value={question} aria-label="输入示例问题" placeholder="想讨论什么？" onChange={event => onChange({ question: event.target.value })} /><button disabled={!question.trim()} onClick={() => onChange({ asked: true })}>查看演示回应<ArrowUpRight /></button>{asked && <p className="np-ai-reply">先明确最重要的目标，再把下一步拆到可以直接开始的程度。</p>}<small>内容为交互示意，未连接 AI 服务。</small></div>}
  </section>;
}

export const ProductDemo = memo(function ProductDemo({ view, mode = "native", workspace, onWorkspaceChange, modules = [] }: { view: "hero" | "full" | "modules"; mode?: "native" | "virtual"; workspace?: number; onWorkspaceChange?: (index: number) => void; modules?: ModuleId[] }) {
  const [internalScene, setInternalScene] = useState(view === "hero" ? 1 : 0);
  const scene = Math.max(0, Math.min(3, workspace ?? internalScene));
  const [fronts, setFronts] = useState(SCENES.map(s => s.initialFront));
  const [shots, setShots] = useState<Shot[]>([{ id: 1, kind: "chart" }, { id: 2, kind: "paper" }, { id: 3, kind: "code" }]);
  const [attachments, setAttachments] = useState<Attachments>({});
  const [notice, setNotice] = useState("");
  const [openModule, setOpenModule] = useState<ModuleId | null>(() => view === "modules" && modules.includes("notes") ? "notes" : null);
  const [size, setSize] = useState({ width: 0, height: 0 });
  const [overview, setOverview] = useState(false);
  const [moduleData, setModuleData] = useState<ModuleState>({ note: "先把想法留下来。\n这次最值得继续讨论的，是窗口与输入之间的关系。", tasks: [false, true, false], question: "", asked: false });
  const viewport = useRef<HTMLDivElement>(null);
  const sceneRef = useRef(scene);
  const frontRef = useRef(fronts);
  const attachTimers = useRef(new Set<ReturnType<typeof setTimeout>>());
  const voice = useVoice();
  const previousScene = useRef(scene);
  const [switching, setSwitching] = useState(false);
  useEffect(() => { sceneRef.current = scene; frontRef.current = fronts; }, [scene, fronts]);
  useEffect(() => { if (openModule && !modules.includes(openModule)) setOpenModule(null); }, [modules, openModule]);
  useEffect(() => {
    if (previousScene.current === scene) return;
    previousScene.current = scene; setSwitching(true);
    const t = setTimeout(() => setSwitching(false), 220); return () => clearTimeout(t);
  }, [scene]);
  useEffect(() => {
    const node = viewport.current;
    if (!node) return;
    const observer = new ResizeObserver(([entry]) => { const { width, height } = entry.contentRect; setSize({ width, height }); });
    observer.observe(node); return () => observer.disconnect();
  }, []);
  useEffect(() => () => { attachTimers.current.forEach(timer => clearTimeout(timer)); }, []);
  const activate = (index: number, id?: string) => {
    setInternalScene(index); onWorkspaceChange?.(index);
    if (id) setFronts(current => current.map((old, n) => n === index ? id : old));
    setNotice(""); setOpenModule(null);
  };
  const attach = (shot: Shot) => {
    const target = SCENES[scene].windows.find(win => win.id === fronts[scene]);
    if (target?.kind !== "draft") {
      setShots(current => current.map(item => item.id === shot.id ? { ...item, status: "failed" } : item));
      setNotice("截图仍在。先点选这个空间里的草稿窗口，再附加。"); return;
    }
    const capturedScene = scene, targetId = target.id;
    setShots(current => current.map(item => item.id === shot.id ? { ...item, status: "attaching" } : item));
    setNotice("正在向当前示例草稿附加……");
    const timer = setTimeout(() => {
      attachTimers.current.delete(timer);
      if (sceneRef.current !== capturedScene || frontRef.current[capturedScene] !== targetId) {
        setShots(current => current.map(item => item.id === shot.id ? { ...item, status: "failed" } : item));
        setNotice("目标已改变，截图保留。没有附加到其他窗口。"); return;
      }
      setAttachments(current => ({ ...current, [targetId]: [...(current[targetId] || []), { ...shot, status: undefined }] }));
      setShots(current => current.filter(item => item.id !== shot.id));
      setNotice("截图已放入当前示例草稿，尚未发送。");
    }, 430);
    attachTimers.current.add(timer);
  };
  const fullFit = view === "full" && (size.width >= 700 || overview);
  const scale = size.height ? (fullFit ? Math.min(size.width / SCREEN_W, size.height / SCREEN_H) : size.height / SCREEN_H) : 1;
  const offsetX = fullFit ? Math.max(0, (size.width - SCREEN_W * scale) / 2) : size.width - SCREEN_W * scale;
  const offsetY = fullFit ? Math.max(0, (size.height - SCREEN_H * scale) / 2) : 0;
  const activateCurrentWindow = useCallback((id: string) => { setFronts(current => current.map((old, n) => n === scene ? id : old)); setNotice(""); }, [scene]);
  return <div className={`np-product np-product-${view} ${overview ? "np-product-overview" : ""}`}>
    <div className="np-viewport" ref={viewport}>
      <div className="np-desktop" style={{ width: SCREEN_W, height: SCREEN_H, transform: `translate(${offsetX}px, ${offsetY}px) scale(${scale})`, opacity: size.width ? 1 : 0 }}>
        <div className={`np-active-scene ${switching ? "np-scene-changing" : ""}`}><WorkspaceScene index={scene} front={fronts[scene]} attachments={attachments} onActivate={activateCurrentWindow} /></div>
        <div className="np-menubar" aria-hidden="true"><span><i />{SCENES[scene].windows.find(win => win.id === fronts[scene])?.kind === "code" ? "Code" : "工作空间"}<b>文件　 编辑　 显示　 窗口</b></span><span>星期一　09:41</span></div>
        <aside className="np-rail" aria-label="Nearpane 桌面边缘面板">
          <div className="np-core-tools"><VoicePanel voice={voice} /><div className="np-tray-envelope"><CaptureTray shots={shots} setShots={setShots} onAttach={attach} onNotice={setNotice} /></div>
            {modules.length > 0 && <div className="np-module-strip" aria-label="自选常驻模块">{modules.map(id => { const { label, Icon } = MODULES[id]; return <button key={id} title={label} aria-label={`打开${label}`} aria-pressed={openModule === id} onClick={() => { setOpenModule(current => current === id ? null : id); setNotice(""); }}><Icon /></button>; })}</div>}
          </div>
          <div className="np-spaces" aria-label={mode === "native" ? "原生桌面空间" : "Nearpane 工作区"}>{SCENES.map((_, index) => <SpacePreview key={index} index={index} current={scene === index} front={fronts[index]} attachments={attachments} mode={mode} onSelect={() => activate(index)} onWindow={id => activate(index, id)} />)}</div>
          {openModule && <ModuleOverlay key={openModule} module={openModule} onClose={() => setOpenModule(null)} data={moduleData} onChange={patch => setModuleData(current => ({ ...current, ...patch }))} />}
          {notice && <div className="np-rail-notice" role="status"><span>{notice}</span><button aria-label="关闭提示" onClick={() => setNotice("")}><X /></button></div>}
        </aside>
      </div>
    </div>
    <div className="np-demo-controls">{view === "hero" ? <button className="np-space-demo" onClick={() => activate((scene + 1) % 4)}><ArrowUpRight />试试切换一个空间</button> : view === "modules" ? <span className="np-module-demo-hint">点击侧栏的模块入口，展开你的工具。</span> : <button className="np-speech-demo" onClick={voice.simulate}><Play />{voice.state === "listening" ? "结束话语示例" : "播放一段话语示例"}</button>}<span>{view === "hero" ? "或直接点右侧的窗口。" : view === "modules" ? "" : "点一个空间，或直接点里面的窗口。"}</span>{view === "full" && size.width < 700 && <button className="np-view-toggle" onClick={() => { setOverview(current => !current); requestAnimationFrame(() => viewport.current?.scrollIntoView({ block: "center", behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" })); }}><Maximize />{overview ? "回到可读近景" : "查看完整桌面"}</button>}</div>
    <span className="np-accessible-status" role="status" aria-live="polite">{voice.notice}</span>
  </div>;
});

export function VoiceDetail() {
  const flow = useContext(FlowDemoContext);
  const voice = useVoice(flow?.recordCopiedText);
  return <div className="np-detail np-voice-detail"><div className="np-voice-detail-stage"><VoicePanel voice={voice} /></div><button className="np-detail-action" onClick={voice.simulate}><Play />{voice.state === "listening" ? "结束话语示例" : "播放一段示例，看看下一句如何接上"}</button><span className="np-accessible-status" role="status">{voice.notice}</span></div>;
}

export function CaptureDetail() {
  const flow = useContext(FlowDemoContext);
  const [draftText, setDraftText] = useState("");
  const [shots, setShots] = useState<Shot[]>([{ id: 1, kind: "chart" }, { id: 2, kind: "paper" }, { id: 3, kind: "code" }]);
  const [notice, setNotice] = useState("点截图入口，看看菜单如何独占一行。");
  const [attached, setAttached] = useState<Shot[]>([]);
  return <div className="np-detail np-capture-detail"><div className="np-capture-detail-stage"><CaptureTray shots={shots} setShots={setShots} onNotice={setNotice} onAttach={shot => { setAttached(current => [...current, shot]); setShots(current => current.filter(item => item.id !== shot.id)); setNotice("已附加到下方示例草稿，尚未发送。"); }} /></div><div className="np-detail-draft"><span>同一份示例草稿</span>{attached.length > 0 && <div>{attached.map(shot => <span className="np-detail-attachment" key={shot.id}><ShotImage kind={shot.kind} /></span>)}</div>}<textarea className="np-flow-draft-text" aria-label="可编辑的同一份示例草稿" value={draftText} placeholder="文字和截图，可以放在这里。" onChange={event => setDraftText(event.target.value)} /><span className="np-detail-draft-bottom"><Plus /><span>未发送</span></span></div><button className="np-detail-paste" disabled={!flow?.copiedText} title={flow?.copiedText ? "将刚才复制的文字粘贴到这份示例草稿" : "请先点击上方语音卡片的复制按钮"} onClick={() => { if (flow?.copiedText) { setDraftText(flow.copiedText); setNotice("文字已粘贴到同一份示例草稿，尚未发送。"); } }}><Clipboard />演示粘贴文字<span>网页示意</span></button><p className="np-detail-notice" role="status">{notice}</p></div>;
}
