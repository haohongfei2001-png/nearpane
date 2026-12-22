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

// Board dimensions are native points. Keep the site's compact controls
// reachable even in a shallow horizontal layout. Login can scroll vertically.
exports.boardZoom = (width, height, login) => {
  const horizontal = width / (login ? 360 : 320)
  const vertical = login ? 1 : height / 340
  return Math.max(0.5, Math.min(1, horizontal, Math.max(0.75, vertical)))
}
