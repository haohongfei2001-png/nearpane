'use strict'
// Loaded only in the packaged, script-free status bar. Never in a website.
const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  const button = document.getElementById('return')
  button.addEventListener('click', () => ipcRenderer.send('dot-return'))
  ipcRenderer.on('dot-status', (_, note, action, loading, voice) => {
    const status = document.getElementById('note')
    status.textContent = note
    status.title = note
    document.body.classList.toggle('voice', !!voice)
    document.querySelector('aside').hidden = !action && !loading
    button.hidden = !action
    button.textContent = action
    document.querySelector('progress').hidden = !loading
  })
})
