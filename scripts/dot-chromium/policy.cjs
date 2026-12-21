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
exports.loginHint = url => {
  if (url.hostname === 'appleid.apple.com' || url.hostname === 'account.apple.com')
    return '此窗口暂不支持通行密钥，请用 Apple 账户密码。'
  if (['auth.openai.com', 'auth0.openai.com', 'auth.chatgpt.com'].includes(url.hostname) ||
      url.pathname === '/auth' || url.pathname.startsWith('/auth/'))
    return '通行密钥暂不可用。可选择“通过 Apple 继续”。'
  return ''
}
exports.loginBounds = (frame, area) => {
  const width = Math.min(area.width, Math.max(800, frame.width))
  const right = frame.x + frame.width / 2 >= area.x + area.width / 2
  const anchor = right ? frame.x + frame.width - width : frame.x
  const x = Math.max(area.x, Math.min(anchor, area.x + area.width - width))
  return { ...frame, x, width }
}
