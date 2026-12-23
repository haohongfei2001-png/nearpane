'use strict'
// The native host alone holds the write end of this pipe. Observe EOF on a
// separate event loop: a synchronous system prompt can block Electron's UI.
// Keep normal shutdown on the main thread so Chromium can flush its store.
const { parentPort } = require('node:worker_threads')
const { Socket } = require('node:net')
const { createInterface } = require('node:readline')
const pipe = new Socket({ fd: 0, readable: true, writable: false })
const lines = createInterface({ input: pipe, terminal: false })
let retiring = false
function retire() {
  if (retiring) return
  retiring = true
  parentPort.postMessage('quit')
  // Well beyond the 2.5s checkpoint. Only this helper, never a PID supplied
  // by the host or a different instance of Electron.
  setTimeout(() => process.kill(process.pid, 'SIGKILL'), 12000)
}
lines.on('line', line => {
  if (line === 'quit') retire()
  else if (!retiring) parentPort.postMessage(line)
})
lines.on('close', retire)
lines.on('error', retire)
pipe.on('error', retire)
