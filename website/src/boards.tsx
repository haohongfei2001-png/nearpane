import { useState } from "react";

const musicViews = [
  {
    id: "controls",
    name: "移入控制",
    image: "assets/music/desktop-controls.webp",
    alt: "阅读文稿时，右侧音乐板显示 Josh Woodward 的 Good To Go、专辑封面、当前歌词和播放控制。",
    caption: "把指针移到音乐板上，查看封面、暂停或切歌。",
  },
  {
    id: "reading",
    name: "跟随歌词",
    image: "assets/music/desktop-reading.webp",
    alt: "移开指针，音乐板收起播放控制，右侧只留下 Good To Go 的同步歌词。",
    caption: "移开指针，回到文稿。正在唱的那一句，依然在旁边。",
  },
] as const;

export function MusicSection() {
  const [view, setView] = useState<(typeof musicViews)[number]>(musicViews[0]);
  return (
    <section className="music" id="music" aria-labelledby="music-heading">
      <div className="section-container">
        <div className="section-label"><span>01</span><span className="label-rule" /><span>音乐板 · LyricTile</span></div>
        <div className="section-heading music-head">
          <h2 id="music-heading">音乐，<br />留在手边。</h2>
          <div className="music-intro">
            <p>一边读文稿，一边听歌。<br />想看清刚才那句歌词，往旁边看一眼。</p>
            <p className="music-included"><span data-release-preinstalled="">音乐板已随 Nearpane 预装，无需另外下载。</span></p>
          </div>
        </div>
        <figure className="music-showcase">
          <div className="music-frame" id="music-frame">
            <img id="music-scene" src={view.image} width="3840" height="2160" decoding="async" fetchPriority="low" alt={view.alt} />
          </div>
          <figcaption className="music-caption">
            <span id="music-caption-text" aria-live="polite">{view.caption}</span>
            <div className="music-views" role="group" aria-label="查看音乐板的真实开发画面">
              {musicViews.map(option => (
                <button key={option.id} type="button" data-music-view={option.id} aria-controls="music-scene"
                  aria-pressed={option.id === view.id} className={option.id === view.id ? "is-selected" : ""}
                  onClick={() => setView(option)}>{option.name}</button>
              ))}
            </div>
          </figcaption>
        </figure>
        <div className="music-details">
          <div><h3>跟着歌声走</h3><p>有同步歌词时，当前句随进度高亮。<br />也可以导入自己的歌词文件。</p></div>
          <div><h3>暂停，也留在</h3><p>暂停时，歌名和进度留在原处。<br />退出播放器，音乐板自动收起。</p></div>
          <div><h3>和截图板一起用</h3><p>听歌时遇到想留下的画面，<br />点一下旁边的相机，随手截下来。</p></div>
        </div>
        <p className="music-source">原生开发画面 · Apple Music 实际播放 · 本地同步歌词。
          <span>歌曲与封面来自 <a href="https://www.joshwoodward.com/" target="_blank" rel="noopener noreferrer">Josh Woodward</a>，<i>Good To Go / The Simple Life</i>，<a href="credits.html#music">CC BY 3.0 US</a>。</span>
        </p>
      </div>
    </section>
  );
}

const sampleNote = `上午核对了两组数据。中心部分的结果仍然接近，差异主要出现在边缘。

把两张图叠在一起，才发现两条曲线从同一个位置开始分开。

刚才讨论时想到，两次测量时的室温差了几度。先记在这里，明天把温度固定下来，再做一遍。

还有一个问题，为什么偏偏是边缘？`;

export function NotebookSection() {
  return (
    <section className="notebook-feature" id="notebook" aria-labelledby="notebook-heading">
      <div className="section-container notebook-inner">
        <div className="notebook-copy">
          <div className="section-label"><span>04</span><span className="label-rule" /><span>记事本 · Continuous Notebook</span></div>
          <h2 id="notebook-heading">一本本子。<br />一直写下去。</h2>
          <p>写过午夜，仍然是同一篇。到了第二天，停笔约 30 分钟后再打开，眼前就有一页空白。</p>
          <p>向下滚动，昨天写的字还在。想补上一句，点到原处就能接着写。</p>
          <div className="feature-fact"><span className="small-edge" /><span>侧栏只留正文，日期与全文搜索在主窗口仓库。</span></div>
        </div>
        <div className="notebook-sample">
          <textarea className="notebook-paper" aria-label="试写记事本" aria-describedby="notebook-caption"
            spellCheck={false} autoComplete="off" defaultValue={sampleNote} />
          <p className="notebook-caption" id="notebook-caption">试着改写这段话。网页示例不会保存，App 会自动保存在本机。</p>
        </div>
      </div>
    </section>
  );
}
