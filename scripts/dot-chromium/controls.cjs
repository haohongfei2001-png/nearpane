'use strict'
// Loaded only in the packaged, script-free status bar. Never in a website.
const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  const button = document.getElementById('return')
  button.addEventListener('click', () => ipcRenderer.send('dot-return', button.dataset.action))
  ipcRenderer.on('dot-status', (_, note, action, loading, intent, compact, full) => {
    const voice = intent === 'revoke'
    const status = document.getElementById('note')
    status.textContent = note
    status.title = note
    document.body.classList.toggle('voice', voice)
    document.body.classList.toggle('full', full)
    document.body.classList.toggle('waiting', loading && !action)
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
