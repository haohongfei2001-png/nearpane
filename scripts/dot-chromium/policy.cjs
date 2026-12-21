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
