"""Only compiled into the distinct offline QA bundle. Local test data only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import subprocess
import threading
import time
import uuid

def prepare(code):
    policy = code/'policy.cjs'
    policy.write_text(policy.read_text() + """
const port = Number(process.argv.at(-1))
exports.base = 'http://127.0.0.1:' + port
exports.trusted = url => { try { return new URL(url).origin === exports.base } catch { return false } }
""")
    file = code/'main.cjs'
    text = file.read_text().replace("'https://chatgpt.com/dots'", "require('./policy.cjs').base + '/'")
    assert 'https://chatgpt.com' not in text
    # The fixture is a separate signed bundle and can only reach loopback.
    # Confirm the packaged feedback strip actually paints, then test its exit.
    test = """
    process.on('uncaughtException', err => { console.error(err.stack);app.exit(3) })
    const time = Date.now()
    const qa = async () => {
      if (!ready) await require('node:events').once(panel.webContents, 'did-finish-load')
      const ui = script => panel.webContents.executeJavaScript(script)
      if (!await ui("document.getElementById('note').textContent.length > 0")) throw Error('no controls')
      console.log('controls ready (ms)', Date.now() - time)
      if (process.env.DOT_FIXTURE !== 'return') return
      if (!popup?.painted) await new Promise(resolve => {
        const wait = setInterval(() => { if (popup?.painted) { clearInterval(wait); resolve() } }, 10)
      })
      if (BrowserWindow.getAllWindows().length !== 1 || popup.webContents.session !== store) throw Error('child')
      if (popup.getBounds().y !== 40) throw Error('overlay')
      if (!popup.hint || !beforeLogin) throw Error('login did not expand')
      if (panel.getSize()[0] !== Math.min(800,screen.getDisplayMatching(panel.getBounds()).workArea.width)) throw Error('layout')
      for (const v of [root, popup]) {
        const available = await v.webContents.executeJavaScript("typeof window.PublicKeyCredential")
        console.log('offline passkey surface', available)
        if (available !== 'undefined') throw Error('unsupported passkey surface advertised')
      }
      const prior = beforeLogin
      panel.setSize(350, 500)
      layout()
      if (popup.getBounds().width !== panel.getContentSize()[0]) throw Error('resize')
      if (!await ui("!document.getElementById('return').hidden")) throw Error('not shown')
      const done = require('node:events').once(popup.webContents, 'destroyed')
      await ui("document.getElementById('return').click()")
      await done
      if (popup || root.getBounds().y !== 0 || panel.getBounds().width !== prior.width) throw Error('parent not restored')
      console.log('PASS single-window child, narrow width, return and opener')
      const base = require('./policy.cjs').base
      const wc = root.webContents
      const check = async (fn, why, ms = 2200) => {
        const deadline = Date.now() + ms
        while (!(await fn())) {
          if (Date.now() > deadline) throw Error(why)
          await new Promise(r => setTimeout(r, 30))
        }
      }
      const localAction = () => ui("document.getElementById('return').textContent")
      panel.emit('will-move')
      await wc.loadURL(base + '/auth/choice')
      if (!beforeLogin || panel.getSize()[0] < Math.min(800, screen.getDisplayMatching(panel.getBounds()).workArea.width)) throw Error('drag prevented login layout')
      if (!await wc.executeJavaScript("document.images[0].naturalWidth === 32 && document.images[1].complete && !document.images[1].naturalWidth")) throw Error('image loading')
      if (!await wc.executeJavaScript("document.querySelectorAll('button').length === 1 && !window.waiting")) throw Error('unexpected confirmation')
      await wc.executeJavaScript("document.querySelector('button').click()")
      await check(async () => await localAction() === '重新开始', 'missing exit for pending action')
      wc.emit('unresponsive')
      await check(() => ui("document.getElementById('note').textContent.includes('没有响应')"), 'stalled')
      wc.emit('responsive')
      const back = require('node:events').once(wc, 'did-finish-load')
      await ui("document.getElementById('return').click()")
      await back
      if (wc.getURL() !== home || root.getBounds().y !== 0) throw Error('failed to recover')
      console.log('PASS image success and 404, one choice, pending action and host return')
      const slow = wc.loadURL(base + '/slow')
      await check(() => ui("document.getElementById('note').textContent.includes('较慢')"), 'no slow feedback', 5500)
      await slow
      await check(async () => root.getBounds().y === 0 && !await localAction(), 'stale status after load')
      console.log('PASS slow page warning and automatic recovery')
      finish()
    }
    qa().catch(e => {console.error(e.message);app.exit(2)})
    """
    marker = '  createPage()\n  loadHome()'
    assert marker in text
    text = text.replace(marker, test+marker)
    file.write_text(text.replace("'Nearpane Dot'", "'Nearpane Dot QA'"))

if __name__ == '__main__':
    tag = 'fixture' + uuid.uuid4().hex
    outcome = threading.Event()
    results = []
    class Page(BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_GET(self):
            if self.path == '/':
                # Returning to home inside one running helper retains the
                # temporary test marker. A process restart must drop it.
                temporary = tag+'session=temp' in self.headers.get('Cookie','').split('; ')
                assert temporary == (return_test and bool(results))
                results.append(tag+'=test' in self.headers.get('Cookie','').split('; '))
                body = """<script>
                if (!localStorage.getItem('MARKER')) {
                    localStorage.setItem('MARKER','test')
                    window.onmessage = e => {
                        if (e.origin === location.origin && e.data === 'ok') fetch('/opener')
                    }
                    window.open('/jump')
                } else {
                    localStorage.removeItem('MARKER')
                    fetch('/stored')
                }
                </script>""".replace('MARKER',tag)
            elif self.path == '/auth/choice':
                body = """<img src="/icon.svg"><img src="/absent.svg">
                    <button onclick="window.waiting=true;this.disabled=true">Continue</button>"""
            elif self.path == '/icon.svg':
                body = '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle r="10"/></svg>'
            elif self.path == '/slow':
                time.sleep(5)
                body = '<p>Ready</p>'
            elif self.path == '/jump':
                self.send_response(302)
                self.send_header('Location', '/auth/popup')
                self.end_headers()
                return
            elif self.path == '/auth/popup' and return_test:
                body = '<title>Offline sign-in</title><p>Waiting for cancel</p>'
            elif self.path == '/auth/popup':
                body = """<script>if (window.opener) {
                    window.opener.postMessage('ok',location.origin); window.close()
                }</script>"""
            elif self.path in ['/opener','/stored']:
                results.append(self.path)
                outcome.set()
                body = 'ok'
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header('Content-Type','image/svg+xml' if self.path == '/icon.svg' else 'text/html')
            self.send_header('Cache-Control','no-store')
            if self.path == '/':
                self.send_header('Set-Cookie', f'{tag}session=temp; Path=/; HttpOnly; SameSite=Lax')
                age = 0 if results[-1] else 180
                self.send_header('Set-Cookie', f'{tag}=test; Max-Age={age}; Path=/; HttpOnly; SameSite=Lax')
            self.end_headers()
            self.wfile.write(body.encode())
    server = ThreadingHTTPServer(('127.0.0.1',0),Page)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    exe = Path(__file__).resolve().parents[2] / '.build/dot/qa/Nearpane Dot QA.app/Contents/MacOS/Electron'
    return_test = False
    for attempt in range(2):
        outcome.clear()
        with subprocess.Popen([exe, str(server.server_port)], stdin=subprocess.PIPE) as child:
            try:
                if not outcome.wait(10):
                    raise RuntimeError((child.poll(),results))
                if not attempt:
                    # A second host must not open the same profile while the
                    # first instance owns it. Swift can retry only this exit.
                    denied = subprocess.run([exe, str(server.server_port)], stdin=subprocess.DEVNULL, timeout=5)
                    assert denied.returncode == 73, denied.returncode
                    print('PASS busy helper signals the native host')
                child.stdin.write(b'quit\n')
                child.stdin.flush()
                assert child.wait(timeout=8) == 0
            finally:
                if child.poll() is None: child.kill()
    assert results == [False,'/opener',True,'/stored'], results
    tag = "fixture"+uuid.uuid4().hex
    results.clear()
    return_test = True
    with subprocess.Popen([exe, str(server.server_port)], stdin=subprocess.PIPE,
                          env=dict(os.environ, DOT_FIXTURE='return')) as proc:
        try:
            assert proc.wait(timeout=20) == 0
        finally:
            if proc.poll() is None: proc.kill()
    server.shutdown()
    print('PASS offline opener, persistent HttpOnly marker and localStorage across launches')
