'use strict'
// Loaded only in the packaged, script-free status bar. Never in a website.
const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  const button = document.getElementById('return')
  // The same button can turn from dismiss into revoke while held.
  let revision, pressed
  button.addEventListener('pointerdown', event => {
    if (event.button === 0) pressed = revision
  })
  button.addEventListener('pointercancel', () => { pressed = undefined })
  button.addEventListener('keydown', event => {
    if (event.key !== ' ' && event.key !== 'Enter') return
    // Holding Enter must not activate a replacement action after dismissal.
    if (event.repeat) { event.preventDefault(); return }
    pressed = revision
  })
  button.addEventListener('click', () => {
    const original = pressed
    pressed = undefined
    if (button.hidden || (original !== undefined && original !== revision)) return
    ipcRenderer.send('dot-return', button.dataset.action, revision)
  })
  ipcRenderer.on('dot-status', (_, note, action, loading, intent, compact, full, current) => {
    revision = current
    const voice = intent === 'revoke'
    const status = document.getElementById('note')
    status.textContent = note
    status.title = note
    document.body.classList.toggle('voice', voice)
    document.body.classList.toggle('full', full)
    document.body.classList.toggle('waiting', loading && full)
    document.body.classList.toggle('failed', full && !loading)
    document.querySelector('aside').hidden = !action && !loading
    button.hidden = !action
    button.dataset.action = intent
    button.title = voice ? '立即关闭本页的麦克风权限并重载，未发送的内容可能丢失' : ''
    document.body.classList.toggle('compact', !!compact)
    button.textContent = action
    document.querySelector('progress').hidden = !loading
  })
})
