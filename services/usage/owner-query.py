"""Only run the fixed aggregate query. No web server, auth header or data cache."""
from pathlib import Path
import json, subprocess, sys

here = Path(__file__).resolve().parent
config = here / 'wrangler.production.json'
cli = Path.home() / 'Library/Application Support/NearpaneOwner/node_modules/.bin/wrangler'
if not config.is_file() or not cli.is_file():
    sys.exit(2)
try:
    result = subprocess.run([str(cli), 'd1','execute','nearpane-usage',
        '--config',str(config),'--remote','--json','--command',(here/'summary.sql').read_text()],
        check=True, timeout=35, stdin=subprocess.DEVNULL, capture_output=True)
    rows = json.loads(result.stdout)[0]['results']
    if not rows or any(set(r) != {'kind','label','a','b','c'} for r in rows):
        sys.exit(3)
    print(json.dumps(rows))
except Exception:
    sys.exit(4)
