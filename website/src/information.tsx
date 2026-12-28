import { ArrowUpRight, ChevronDown } from "lucide-react";

const available = [
  ["music", "音乐板", "预装 · 默认启用", "听 Apple Music 时，歌词跟着进度走。移入指针就能暂停或切歌。"],
  ["riftlet", "截图板 Riftlet", "随应用预装", "点相机截下眼前的窗口。需要对比时，向下翻出上一张。"],
  ["dot", "dot", "内置入口 · 按需开启", "点一下打开 dot。在侧栏里登录官方网页，边读边问。收起后，再点一下继续。"],
  ["voice", "语音板 Saytile", "内置 · 默认启用", "点一下开始收音。把刚说完的一段复制到文档，或在仓库回听原音。"],
  ["notebook", "记事本", "内置 · 默认启用", "打开就能接着写。回到主窗口，可以按日期查找，也可以搜索全文。"],
  ["tasks", "待办板", "内置 · 默认启用", "完成一件，勾掉一件。第二天打开，顺序和勾选状态都还在。"],
];

export function AvailableModules() {
  return <div className="section-container" id="available">
    <div className="module-grid" role="group" aria-label="Nearpane 模块与获取方式">
      {available.map(([id, name, status, description]) => (
        <a key={id} href={`help.html#${id}`}>
          <strong>{name}</strong>
          <span>{status}</span>
          <p>{description}</p>
          <ArrowUpRight size={16} aria-hidden="true" />
        </a>
      ))}
    </div>
  </div>;
}

export function Questions() {
  return <div className="questions">
    <details><summary>现在可以下载吗？<ChevronDown size={18} /></summary>
      <p data-download-faq="">请在<a href="release-notes.html">发行说明</a>查看当前版本、安装包和兼容范围。</p></details>
    <details><summary>页面里的空间切换和语音输入已经开放了吗？<ChevronDown size={18} /></summary>
      <p>全新安装会显示语音板，点击收音键才开始录音。窗口避让和分屏可在「空间管理」中开启。演示中的空间调度仍在开发。网页使用示例窗口和预设文字。演示不会操作你的桌面，也不会打开麦克风。</p></details>
    <details><summary>全屏工作时，侧栏会挡住窗口吗？<ChevronDown size={18} /></summary>
      <p>原生全屏窗口保持原有大小。开启全屏工具后，屏幕边缘会保留一列按钮。可以沿边拖动按钮板，或在设置里关闭全屏工具。<a href="help.html#fullscreen">查看全屏设置</a></p></details>
    <details><summary>侧栏里看不到的截图和文件，去哪里找？<ChevronDown size={18} /></summary>
      <p>向下滚动截图板或打开截图仓库，就能找到以前的截图。新版已移除文件板和文件仓库入口，旧资料仍在本机。<a href="help.html#files">升级后如何取回旧文件</a></p></details>
    <details><summary>音乐板需要另外安装吗？<ChevronDown size={18} /></summary>
      <p>音乐板随 Nearpane 预装。没有同步歌词时，可以在歌曲菜单里导入自己的歌词文件。<a href="help.html#music">查看音乐板帮助</a></p></details>
    <details><summary>第一次打开，需要哪些权限？<ChevronDown size={18} /></summary>
      <p>连接播放器、截取屏幕和向网页草稿附加截图时，App 会按需请求权限。辅助功能用于窗口避让和全屏识别。<a href="help.html#permissions">查看权限说明</a></p></details>
  </div>;
}
