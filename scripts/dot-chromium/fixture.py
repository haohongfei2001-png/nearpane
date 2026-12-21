"""Only compiled into the distinct offline QA bundle. Local test data only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import threading
import uuid

def prepare(code):
    (code/'policy.cjs').write_text("""
const port = Number(process.argv.at(-1))
exports.base = 'http://127.0.0.1:' + port
exports.trusted = url => { try { return new URL(url).origin === exports.base } catch { return false } }
""")
    file = code/'main.cjs'
    text = file.read_text().replace("'https://chatgpt.com/dots'", "require('./policy.cjs').base + '/'")
    assert 'https://chatgpt.com' not in text
    file.write_text(text.replace("'Nearpane Dot'", "'Nearpane Dot QA'"))

if __name__ == '__main__':
    tag = 'fixture' + uuid.uuid4().hex
    outcome = threading.Event()
    results = []
    class Page(BaseHTTPRequestHandler):
        def log_message(self, *args): pass
        def do_GET(self):
            if self.path == '/':
                assert tag+'session=temp' not in self.headers.get('Cookie','').split('; ')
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
            elif self.path == '/jump':
                self.send_response(302)
                self.send_header('Location', '/popup')
                self.end_headers()
                return
            elif self.path == '/popup':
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
            self.send_header('Content-Type','text/html')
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
    for attempt in range(2):
        outcome.clear()
        with subprocess.Popen([exe, str(server.server_port)], stdin=subprocess.PIPE) as child:
            try:
                if not outcome.wait(10):
                    raise RuntimeError((child.poll(),results))
                child.stdin.write(b'quit\n')
                child.stdin.flush()
                assert child.wait(timeout=8) == 0
            finally:
                if child.poll() is None: child.terminate()
    server.shutdown()
    assert results == [False,'/opener',True,'/stored'], results
    print('PASS offline opener, persistent HttpOnly marker and localStorage across launches')
