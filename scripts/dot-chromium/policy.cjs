'use strict'
const questionRow = require('./question-row.cjs')
const allowed = new Set([
  'chatgpt.com', 'www.chatgpt.com', 'auth.openai.com', 'auth0.openai.com',
  'auth.chatgpt.com', 'appleid.apple.com', 'account.apple.com'
])
exports.trusted = value => {
  try {
    const u = new URL(value)
    return u.protocol === 'https:' && allowed.has(u.hostname) && !u.port && !u.username && !u.password
  } catch { return false }
}

// Keep the provider's own controls intact. Only the containing window and
// Nearpane's separate local status strip change while signing in.
exports.loginInfo = url => {
  if (['chatgpt.com', 'www.chatgpt.com'].includes(url.hostname) && url.pathname === '/auth/login_with')
    return { hint: '', handoff: true }
  if (url.hostname === 'auth.openai.com' && url.pathname === '/oauth/authorize')
    return { hint: '', authorization: true }
  if (url.hostname === 'appleid.apple.com' || url.hostname === 'account.apple.com') {
    const appleAuthorization = url.hostname === 'appleid.apple.com' && url.pathname === '/auth/authorize'
    return { hint: '此窗口暂不支持通行密钥。', appleAuthorization }
  }
  if (['auth.openai.com', 'auth0.openai.com', 'auth.chatgpt.com'].includes(url.hostname) ||
      url.pathname === '/auth' || url.pathname.startsWith('/auth/'))
    return { hint: '' }
  return null
}
exports.loginBounds = (frame, area) => {
  const width = Math.min(area.width, Math.max(800, frame.width))
  const right = frame.x + frame.width / 2 >= area.x + area.width / 2
  const anchor = right ? frame.x + frame.width - width : frame.x
  const x = Math.max(area.x, Math.min(anchor, area.x + area.width - width))
  return { ...frame, x, width }
}

// This panel cannot display a system authenticator. Refuse the operation at
// document level so the website receives a standard, prompt rejection even
// if it calls navigator.credentials.get without checking availability.
exports.limitPasskeys = headers => {
  const name = Object.keys(headers).find(key => key.toLowerCase() === 'permissions-policy') || 'Permissions-Policy'
  const deny = 'publickey-credentials-get=(), publickey-credentials-create=()'
  return { ...headers, [name]: [...(headers[name] || []), deny] }
}

// Screen coordinates are in points, including negative origins on secondary displays.
exports.fitFrame = (frame, area) => {
  const width = Math.min(frame.width, area.width)
  const height = Math.min(frame.height, area.height)
  const x = Math.max(area.x, Math.min(frame.x, area.x + area.width - width))
  const y = Math.max(area.y, Math.min(frame.y, area.y + area.height - height))
  return { x, y, width, height }
}

// Signed attachment links may redirect to the file CDN. Neither redirects
// nor a tab's apparent URL can replace the initiating document's origin.
exports.canDownload = (page, initiator, gesture, chain) => {
  if (!gesture || !['https://chatgpt.com', 'https://www.chatgpt.com'].includes(initiator)) return false
  try {
    const source = new URL(page)
    return source.protocol === 'https:' && !source.username && !source.password &&
      source.origin === initiator && !exports.loginInfo(source) &&
      chain.length > 0 && chain.every(value => {
        const u = new URL(value)
        if (u.protocol === 'blob:') return chain.length === 1 && u.origin === initiator
        return u.protocol === 'https:' && !u.username && !u.password && !u.port &&
          (u.origin === initiator || u.hostname.endsWith('.oaiusercontent.com'))
      })
  } catch { return false }
}

// Treat a media check and an actual request separately. Never infer audio
// from an empty media list or accept a subframe based on its parent tab.
exports.voiceAllowed = (page, permission, details, checkOrigin) => {
  if (permission !== 'media' || !details?.isMainFrame) return false
  try {
    const source = new URL(page)
    if (!exports.trusted(page) || !['chatgpt.com', 'www.chatgpt.com'].includes(source.hostname) ||
        !(source.pathname === '/dots' || source.pathname.startsWith('/dots/')) || exports.loginInfo(source)) return false
    const same = input => exports.trusted(input) && new URL(input).origin === source.origin &&
      !exports.loginInfo(new URL(input))
    if (details.embeddingOrigin && !same(details.embeddingOrigin)) return false
    if (details.securityOrigin && !same(details.securityOrigin)) return false
    if (details.requestingUrl && !same(details.requestingUrl)) return false
    if (checkOrigin !== undefined) return same(checkOrigin) &&
      (details.mediaType === 'audio' || (details.mediaType === undefined && !!details.embeddingOrigin &&
        !!details.requestingUrl))
    return same(details.requestingUrl) && Array.isArray(details.mediaTypes) &&
      details.mediaTypes.length === 1 && details.mediaTypes[0] === 'audio'
  } catch { return false }
}

// Returning to a conversation must not replay an authentication redirect,
// a one-time query, or an unrelated website. Keep only the official route
// and the stable resource identifiers used by Dot deep links in memory.
const stableUUID = '(?:[0-9a-f]{32}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})'
const dotIdentifier = new RegExp('^' + stableUUID + '(?:~[0-9a-f]{32})?$', 'i')
const messageIdentifier = new RegExp('^(?:Sentinel_[0-9a-f]{32}|' + stableUUID + ')$', 'i')
exports.conversationReturnURL = (value, home) => {
  try {
    const u = new URL(value), base = new URL(home)
    const route = base.pathname.replace(/\/$/, '')
    if (u.origin !== base.origin || u.username || u.password ||
        (u.pathname !== (route || '/') && (!route || !u.pathname.startsWith(route + '/')))) return undefined
    const result = new URL(u.pathname, base.origin)
    // The public Dot link uses /dots?id=DOT_ID&message_id=MESSAGE_ID.
    // Require one well-formed Dot identifier; a message without its parent
    // cannot identify a conversation. Ignore all other queries and fragments.
    if (route && (u.pathname === route || u.pathname === route + '/')) {
      const dots = u.searchParams.getAll('id'), messages = u.searchParams.getAll('message_id')
      if (dots.length === 1 && dotIdentifier.test(dots[0])) {
        result.searchParams.set('id', dots[0])
        if (messages.length === 1 && messageIdentifier.test(messages[0])) {
          result.searchParams.set('message_id', messages[0])
        }
      }
    }
    return result.href
  } catch { return undefined }
}

// This isolated-world observer exposes only one layout bit. Detect provider
// controls becoming visible/hidden through CSS, attributes and text without
// repeatedly scanning the conversation during streaming.
exports.onboardingObservation = previous => `new Promise(resolve => {
  const selectors = [
    '#onetrust-banner-sdk', '[data-testid*="cookie" i]', '[id*="cookie-banner" i]',
    '[data-testid*="login-button"]', '[data-testid*="signup-button"]',
    '[data-testid="login-button-mobile"]', '[data-testid="log-in-button"]',
    '[data-testid="auth-login-button"]', 'a[href^="https://auth.openai.com/"]',
    'a[href^="/auth/login"]', 'form[action*="/auth/login"]',
    ':is([role="dialog"],[role="alertdialog"],dialog[open]):has(a[href*="cookie" i],a[href*="privacy" i])'
  ].join(',')
  const actions = 'button,a[role="button"]'
  const excluded = 'article,form,[role="log"],[contenteditable="true"]'
  const regions = '[role="dialog"],dialog,header,nav'
  let known = [], pending = false
  const providerAction = el => el?.matches(actions) && !el.closest(excluded) &&
    (el.getBoundingClientRect().y <= 96 || !!el.closest(regions))
  const visible = el => el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden'
  const check = () => {
    pending = false
    const explicit = Array.from(document.querySelectorAll(selectors))
    const controls = Array.from(document.querySelectorAll(actions)).filter(providerAction)
    known = [...explicit, ...controls]
    const needed = explicit.some(visible) || controls.some(el => {
      // Read labels of candidate provider controls only, never message text,
      // prompt fields or any page data outside the layout decision.
      if (!visible(el)) return false
      const label = (el.getAttribute('aria-label') || el.innerText || '').trim().toLowerCase()
      return ['登录','登入','log in','sign in','注册','sign up','接受所有 cookie','accept all cookies'].includes(label)
    })
    if (needed === ${!!previous}) return
    observer.disconnect()
    resolve(needed)
  }
  const isElement = node => node?.nodeType === 1
  // An attribute such as data-testid may be removed, so the current selector
  // alone is not sufficient. Remember only candidate elements in this observer.
  const affectsKnown = el => known.some(control => control === el ||
    control.contains(el) || el.contains(control))
  const related = node => isElement(node) && (affectsKnown(node) || !!node.closest(selectors) ||
    providerAction(node.closest(actions)))
  const couldContainProvider = node => isElement(node) && (related(node) ||
    !!node.querySelector(selectors) ||
    (!node.closest(excluded) && Array.from(node.querySelectorAll(actions)).some(providerAction)))
  const relevant = record => {
    if (record.type === 'characterData') return related(record.target.parentElement)
    if (record.type === 'attributes') return couldContainProvider(record.target)
    return related(record.target) ||
      [...record.addedNodes, ...record.removedNodes].some(couldContainProvider)
  }
  const observer = new MutationObserver(records => {
    if (!pending && records.some(relevant)) {
      pending = true
      requestAnimationFrame(check)
    }
  })
  observer.observe(document.documentElement, { subtree: true, childList: true,
    characterData: true, attributes: true, attributeFilter: [
      'hidden', 'open', 'aria-hidden', 'data-state', 'class', 'style',
      'aria-label', 'role', 'data-testid', 'id', 'href', 'action'
    ] })
  check()
})`

// Scope the base layout and optional question row to the official
// conversation route. Leave authentication and consent pages untouched.
exports.boardStyle = (url, home) => {
  const base = home.pathname.replace(/\/$/, '')
  if (url.origin !== home.origin || (url.pathname !== base && !url.pathname.startsWith(base + '/'))) return ''
  return `
    html, body, body > #root, main { background-color: transparent !important }
    @media (max-width: 460px) {
      html, body, main, main :is(form, footer, [role="log"], [role="textbox"]) {
        min-inline-size: 0 !important; max-inline-size: 100% !important; box-sizing: border-box !important
      }
      body { overflow: auto !important; overscroll-behavior: contain }
      main, main [role="log"] { min-block-size: 0 !important; overflow: auto !important }
      :is(dialog[open], [role="dialog"], [role="alertdialog"]) {
        min-inline-size: 0 !important; max-inline-size: 100dvw !important; max-block-size: 100dvh !important;
        box-sizing: border-box !important; overflow: auto !important
      }
      /* Split only a known conversation layout. Other pages retain document scrolling. */
      main:has(> [role="log"]):has(> :is(form, footer) :is(textarea, [contenteditable="true"])) {
        display: flex !important; flex-direction: column !important; max-block-size: 100dvh !important
      }
      main > [role="log"] { flex: 1 1 auto !important; overscroll-behavior: contain }
      main :is([role="log"], .messages-scroll) :is(pre, table) {
        max-inline-size: 100% !important; overflow-x: auto !important
      }
      main :is([role="log"], .messages-scroll) :is(img, video) {
        max-inline-size: 100% !important; object-fit: contain
      }
      main :is([role="log"], .messages-scroll) :is(p, a) { overflow-wrap: anywhere }
      main :is(form, footer):has(:is(textarea, [contenteditable="true"])) {
        padding-inline: 6px !important; margin-inline: 0 !important; flex-shrink: 0 !important
      }
      main :is(form, footer) :is(textarea, [contenteditable="true"]) {
        min-inline-size: 0 !important; max-inline-size: 100% !important; box-sizing: border-box !important; max-block-size: 38dvh !important; overflow: auto !important
      }
      main :is(form, footer) [role="toolbar"] { flex-wrap: wrap !important; gap: 4px !important }
      main :is(form, footer) button { flex-shrink: 0 !important }
    }
    /* The signed-in shell draws three layers. Keep the website's own controls,
       editor and footer measurement. A tall or wide resize must not restore
       the portrait or leave an invisible profile hit area over the thread. */
    body:has(main.thread-pane > .conversation-footer .composer-wrap) {
      --np-bar: 28px;
      --np-action: 26px;
      --np-key: 30px;
      --np-inset: calc(var(--np-key) + 4px);
      & .shell-header-controls {
        inset-inline: 32px 0 !important; inline-size: auto !important; block-size: var(--np-bar) !important;
        padding: 0 4px 0 0 !important; box-sizing: border-box !important; align-items: center !important;
        overflow-x: auto !important; pointer-events: auto !important
      }
      & .shell-header-controls > :not(button) {
        min-inline-size: max-content !important; block-size: var(--np-bar) !important
      }
      & .shell-header-controls .gap-toolbar-action { gap: 2px !important }
      & .shell-header-controls button {
        min-inline-size: var(--np-action) !important; inline-size: var(--np-action) !important;
        block-size: var(--np-action) !important; padding: 0 !important
      }
      & .origin-top:has(.reply-chain-room-avatar) {
        position: absolute !important; inset: 0 auto auto 3px !important; transform: none !important;
        inline-size: var(--np-bar) !important; block-size: var(--np-bar) !important;
        pointer-events: none !important
      }
      & .origin-top:has(.reply-chain-room-avatar) > div {
        padding: 1px !important; box-sizing: border-box !important
      }
      /* Clip just the portrait and caption, not the accessible name or button.
         The three dots are paint only; clicks still go to the original menu. */
      & .origin-top :has(> .reply-chain-room-avatar) {
        position: relative !important; inline-size: var(--np-action) !important;
        block-size: var(--np-action) !important; flex: none !important
      }
      & .origin-top :is(.reply-chain-room-avatar, .reply-chain-room-avatar + div:not(:has(button))) {
        position: absolute !important; inset: 0 auto auto 0 !important; margin: 0 !important;
        inline-size: 1px !important; block-size: 1px !important; overflow: clip !important;
        clip-path: inset(50%) !important; pointer-events: none !important
      }
      & .origin-top button:has(> .reply-chain-room-avatar) {
        pointer-events: auto !important; min-inline-size: 0 !important; padding: 0 !important
      }
      & .origin-top :has(> .reply-chain-room-avatar) > button {
        position: absolute !important; inset: 0 !important; pointer-events: auto !important;
        inline-size: var(--np-action) !important; block-size: var(--np-action) !important;
        min-inline-size: 0 !important; min-block-size: 0 !important; padding: 0 !important
      }
      & .origin-top :is(button, :has(> button)):has(> .reply-chain-room-avatar)::after {
        content: ""; position: absolute; inset: 0; margin: auto; pointer-events: none;
        inline-size: 3px; block-size: 3px; border-radius: 50%; background: currentColor;
        box-shadow: -5px 0 currentColor, 5px 0 currentColor
      }

      /* The site measures the real footer and adds its own bottom spacer. */
      & main.thread-pane .messages-scroll {
        inset-block: var(--np-bar) 0 !important; block-size: auto !important;
        padding-block-start: 0 !important; overflow-y: auto !important;
        clip-path: inset(0 0 var(--np-footer, var(--np-inset))) !important;
        scroll-padding-block-end: var(--np-footer, var(--np-inset)) !important
      }
      & .messages-scroll > .message-list {
        padding-block-start: 3px !important; padding-inline: 8px !important
      }
      /* A plain log without a trailing spacer still needs to scroll the
         last line past the editor. Do not replace a measured sibling. */
      & .messages-scroll > .message-list:only-child:not(:has(> :last-child:empty)) {
        padding-block-end: var(--np-footer, var(--np-inset)) !important
      }
      & .messages-scroll :is(.message-body, .message-bubble, .markdown-prose-text) {
        font-size: 14px !important; line-height: 20px !important
      }
      & .composer-wrap .ProseMirror, & .composer-wrap .ProseMirror > p {
        font-size: 14px !important; line-height: 22px !important; margin-block: 0 !important;
        min-block-size: 22px !important; overflow-wrap: anywhere
      }
      & .conversation-footer .reply-chain-host {
        max-block-size: max(56px, 100dvh - 64px) !important;
        overflow: auto !important
      }
      /* A tall attachment preview scrolls up from the composer. Only reverse a
         single child so multiple live controls retain their original order. */
      & .conversation-footer .reply-chain-host:has(> :only-child .ProseMirror) {
        display: flex !important; flex-direction: column-reverse !important;
        & > :only-child { flex: none !important; min-inline-size: 0 !important }
      }
      & .composer-wrap:has(.ProseMirror) { padding-block: 0 2px !important }
      & .composer-wrap .mx-auto:has(.ProseMirror) { padding-inline: 4px !important }
      & .composer-wrap div:has(> .justify-self-start):has(> .justify-self-end):has(.ProseMirror) {
        grid-template-columns: auto minmax(0, 1fr) auto !important;
        grid-template-rows: auto !important; padding: 1px 2px !important; gap: 2px !important;
        align-items: center !important;
        & > .justify-self-start { grid-area: 1 / 1 !important }
        & > .justify-self-end { grid-area: 1 / 3 !important }
        & > div:has(.ProseMirror) {
          grid-area: 1 / 2 !important; min-inline-size: 0 !important; margin: 0 !important;
          max-block-size: clamp(22px, round(down, 100dvh - 72px, 22px), 88px) !important; overflow: auto !important
        }
        & div:has(> .text-size-chat) { padding: 0 2px !important }
        & button { inline-size: var(--np-key) !important; block-size: var(--np-key) !important }
      }
      & .conversation-footer > .h-0 > button {
        inset: auto 6px 2px auto !important; transform: none !important;
        translate: none !important; inline-size: 26px !important; block-size: 26px !important
      }
      @media (min-width: 200px) and (min-height: 96px) {
        & .shell-header-controls { inset-inline-end: 32px !important }
        & .conversation-footer > .h-0 > button {
          position: fixed !important; inset: 1px 4px auto auto !important
        }
      }
      @media (max-width: 229px) {
        --np-key: 26px;
        & .shell-header-controls { padding-inline-end: 2px !important }
        & .shell-header-controls .col-span-full { padding-inline-start: 0 !important }
        & .shell-header-controls > .flex { padding-inline: 2px !important }
      }
      @media (max-height: 123px) { --np-key: 26px }
      @media (max-height: 95px) {
        /* Start on the composer, with a scroll back to the whole toolbar.
           Short boards must work even before the first click or focus. */
        & .shell-debug-panel-margins:not(.shell-header-controls):has(main.thread-pane) {
          contain: layout !important; block-size: 100dvh !important; overflow-y: auto !important;
          display: flex !important; flex-direction: column-reverse !important;
          & > :has(main.thread-pane), & > main.thread-pane { min-block-size: 96px !important }
          & > .shell-header-controls, & > .origin-top:has(.reply-chain-room-avatar) {
            inset-block-start: calc(100dvh - 96px) !important
          }
        }
        & .messages-scroll { overscroll-behavior-y: auto !important }
      }
    }
  ` + questionRow.styles
}

// Runs only in the layout world. The site's own spacer keeps the most recent
// reply reachable. Clip paint at the changing footer, without adding a second
// spacer, reading the draft, changing focus or sending data to the host.
function observeFooter(enabled) {
  globalThis.stopNearpaneFooter?.()
  if (!enabled) return
  const selector = 'main.thread-pane > .conversation-footer'
  let footer, pane
  const resize = new ResizeObserver(entries => {
    for (const entry of entries) {
      if (entry.target !== footer) continue
      const height = entry.borderBoxSize[0].blockSize
      pane.style.setProperty('--np-footer', height + 'px')
    }
  })
  function connect(records) {
    if (footer?.isConnected && footer.parentElement === pane && footer.matches(selector)) return
    if (!footer && records && !records.some(change => Array.from(change.addedNodes).some(node =>
        node.nodeType === 1 && (node.matches(selector) || node.querySelector(selector))))) return
    resize.disconnect()
    pane?.style.removeProperty('--np-footer')
    footer = document.querySelector(selector)
    pane = footer?.parentElement
    if (footer) resize.observe(footer, { box: 'border-box' })
  }
  const mounts = new MutationObserver(connect)
  mounts.observe(document.documentElement, { childList: true, subtree: true })
  connect()
  globalThis.stopNearpaneFooter = () => {
    mounts.disconnect()
    resize.disconnect()
    pane?.style.removeProperty('--np-footer')
    delete globalThis.stopNearpaneFooter
  }
}

// CSS belongs to the current document and route, including client-side
// navigation. Serialise asynchronous inserts and removals so a late result
// cannot style the next page or accumulate duplicate style sheets.
exports.boardStyleSync = (wc, styleFor, paste) => {
  let desired = '', applied = '', key, revision = 0, scheduled = false
  let pending = Promise.resolve()
  const trackFooter = async enabled => {
    try {
      await wc.executeJavaScriptInIsolatedWorld(1001, [{
        code: `(${observeFooter})(${enabled});(${questionRow.mount})(${enabled},${questionRow.pasteGuard})`
      }])
      if (enabled && paste && key) void listenForPaste(key)
    } catch { /* Navigation or an unavailable observer leaves the CSS fallback. */ }
  }
  // One waiter per installation. Removing the isolated row resolves the old
  // waiter with false; destruction and navigation discard its execution world.
  async function listenForPaste(installation) {
    try {
      while (installation === key && !wc.isDestroyed()) {
        const request = await wc.executeJavaScriptInIsolatedWorld(1001, [
          { code: 'globalThis.waitForDotPaste?.()' }
        ])
        if (request !== true || installation !== key || !desired) return
        // A lost focus/frame can reject a single request. Re-arm for a new
        // click, never replay the old one into whichever field now has focus.
        try { await paste(wc) } catch { /* Discard just this gesture. */ }
      }
    } catch { /* A replaced page must not receive a previous paste request. */ }
  }
  const remove = async value => {
    if (!value || wc.isDestroyed()) return true
    try { await wc.removeInsertedCSS(value); return true } catch { return false }
  }
  return (url, { newDocument = false, suspended = false } = {}) => {
    let css = ''
    if (!suspended) {
      try { css = styleFor(new URL(url)) } catch { /* Preserve the official page. */ }
    }
    if (newDocument) { key = undefined; applied = '' }
    if (!newDocument && desired === css && (scheduled || applied === css)) return pending
    desired = css
    const stamp = ++revision
    scheduled = true
    pending = pending.catch(() => {}).then(async () => {
      if (stamp !== revision || wc.isDestroyed()) return
      if (key && applied !== css) {
        const old = key
        if (!await remove(old)) return
        if (key === old) {
          key = undefined
          applied = ''
          await trackFooter(false)
        }
      }
      if (stamp !== revision || wc.isDestroyed() || !css || key) return
      let inserted
      try { inserted = await wc.insertCSS(css, { cssOrigin: 'user' }) } catch { return }
      if (stamp !== revision || wc.isDestroyed()) {
        await remove(inserted)
        return
      }
      key = inserted
      applied = css
      await trackFooter(true)
    }).finally(() => { if (stamp === revision) scheduled = false })
    return pending
  }
}
