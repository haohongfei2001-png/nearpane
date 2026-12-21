'use strict'
// Loaded only in the packaged, script-free status bar. Never in a website.
const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  const button = document.getElementById('return')
  button.addEventListener('click', () => ipcRenderer.send('dot-return'))
  ipcRenderer.on('dot-status', (_, note, action, loading) => {
    document.getElementById('note').textContent = note
    button.hidden = !action
    button.textContent = action
    document.querySelector('progress').hidden = !loading
  })
})
