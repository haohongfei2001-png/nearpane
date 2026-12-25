'use strict'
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
  if (url.hostname === 'appleid.apple.com' || url.hostname === 'account.apple.com')
    return { hint: '请用 Apple 账户密码登录，暂不支持通行密钥。' }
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
        exports.loginInfo(source)) return false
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

// Layout-only rules for the official conversation document. No access to
// page data, no synthetic actions, no selectors based on localized labels.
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
      main :is(form, footer):has(:is(textarea, [contenteditable="true"])) {
        padding-inline: 6px !important; margin-inline: 0 !important; flex-shrink: 0 !important
      }
      main :is(form, footer) :is(textarea, [contenteditable="true"]) {
        min-inline-size: 0 !important; max-inline-size: 100% !important; box-sizing: border-box !important; max-block-size: 38dvh !important; overflow: auto !important
      }
      main :is(form, footer) [role="toolbar"] { flex-wrap: wrap !important; gap: 4px !important }
      main :is(form, footer) button { flex-shrink: 0 !important }
    }
  `
}
