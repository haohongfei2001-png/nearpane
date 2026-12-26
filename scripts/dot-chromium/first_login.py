"""Build-time substitutions for the isolated manual first-run check only."""

def prepare(code):
    source = code / 'main.cjs'
    js = source.read_text()
    for marker in ("'persist:dot'", "app.setName('Nearpane Dot')", "store = session.fromPartition(partition)"):
        if js.count(marker) != 1:
            raise RuntimeError('Cannot verify isolated test build')
    js = js.replace("'persist:dot'", "'first-sign-in'")
    start = js.index("app.setName('Nearpane Dot')")
    end = js.index("// DotChromiumPanel understands", start)
    js = js[:start] + """
app.setName('Nearpane Dot First Login')
const fs = require('node:fs')
const scratch = fs.mkdtempSync(path.join(app.getPath('temp'), 'nearpane-dot-first-'))
app.setPath('userData', scratch)
app.setPath('sessionData', scratch)
""" + js[end:]
    js = js.replace("store = session.fromPartition(partition)", """store = session.fromPartition(partition)
  if (store.isPersistent() || store === session.defaultSession ||
      app.getPath('userData') !== scratch || app.getPath('sessionData') !== scratch) {
    app.exit(2)
    return
  }
""")
    source.write_text(js)
    (code/'package.json').write_text('{"main":"main.cjs","name":"nearpane-dot-first-login","version":"0.0.21"}')
