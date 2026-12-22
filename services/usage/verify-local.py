import os,sys,subprocess as sp, time,urllib.request as net,urllib.error, pathlib,json,uuid,socket,signal, tempfile
p=pathlib.Path(__file__).resolve().parent
w=os.environ.get('WRANGLER','wrangler')
def execute(*args):
 try: return sp.check_output([w,'d1','execute','nearpane-usage-local',*base,*args],cwd=p,timeout=45,text=True)
 except sp.CalledProcessError as e:
  print(e.output[-600:]);raise
def request(path,data=None,code=204):
 try:
  with net.urlopen(net.Request('http://127.0.0.1:'+str(port)+path,data=json.dumps(data).encode() if data else None,
                              headers={'Content-Type':'application/json'}),timeout=3) as response:
   assert response.status==code and not response.read()
 except urllib.error.HTTPError as error:
  assert error.code==code and not error.read(),(error.code,code)
with tempfile.TemporaryDirectory() as d:
 base=['--config','wrangler.local.json','--local','--persist-to',d]
 execute('--file','schema.sql')
 with socket.socket() as sock:
  sock.bind(('127.0.0.1',0));port=sock.getsockname()[1]
 with open(os.path.join(d,'runtime'),'w+') as out:
  proc=sp.Popen([w,'dev',*base,'--ip','127.0.0.1','--port',str(port),'--show-interactive-dev-session=false'],cwd=p,
                stdin=sp.DEVNULL,stdout=out,stderr=sp.STDOUT,start_new_session=True)
  try:
   for _ in range(100):
    if proc.poll() is not None: raise RuntimeError('preview stopped')
    try: request('/admin',code=404);break
    except urllib.error.URLError: time.sleep(.2)
   else: raise TimeoutError()
   t=int((time.time()+28800)//86400)
   body=dict(v=1,id=str(uuid.uuid4()),first=t,channel='stable',days=[dict(day=t,build=140,flags=5)])
   request('/v1/daily',dict(body,content='rejected'),400)
   request('/v1/daily',dict(body,channel='test'),400)
   # Compile the exact native transport in a temp folder, substituting only the loopback address.
   src=(p.parents[1]/'Sources/NearpaneCore/UsageMeter.swift').read_text()
   target='https://nearpane-usage.haohongfei2001.workers.dev/v1/daily'
   assert src.count(target)==1
   swift=pathlib.Path(d)/'Native.swift'
   swift.write_text(src.replace(target,'http://127.0.0.1:'+str(port)+'/v1/daily')+"""
enum PublicReleasePreset { static let build = 140 }
@main struct NativeTest {
    static func main() async {
        let day = UsageWindow.today()
        var state = UsageWindow(day:day)
        for feature in [UsageFeature.screenshot, .tasks] {
            _ = state.record(feature,day:day,build:140)
        }
        let payload = state.take(day:day)!
        await UsageTransport.send(payload)
        await UsageTransport.send(payload)
    }
}
""")
   binary=str(swift.with_suffix(''))
   sp.run(['swiftc','-D','DEBUG','-parse-as-library',str(swift),'-o',binary],check=True,timeout=90)
   sp.run([binary],check=True,timeout=35)
   request('/v1/daily',dict(body,id=str(uuid.uuid4()),days=[dict(day=t,build=140,flags=0)]))
   request('/v1/daily',code=404)
  except:
   out.flush();out.seek(0);print(out.read()[-1000:]);raise
  finally:
   if proc.poll() is None: os.killpg(proc.pid,signal.SIGTERM)
   proc.wait(timeout=15)
 rows=json.loads(execute('--json','--command',(p/'summary.sql').read_text()))[0]['results']
 day=next(r for r in rows if r['kind']=='day' and r['label']==t)
 assert (day['a'],day['b'],day['c'])==(2,1,2),day
 assert all(set(r)=={'kind','label','a','b','c'} for r in rows)
 assert next(r for r in rows if r['kind']=='total')['a']==2
 features=next(r for r in rows if r['kind']=='features' and r['label']==1)
 assert (features['a'],features['b'],features['c'])==(1,0,1)
 print('PASS local Swift transport + Worker + D1: 2 running, 1 active, 2 activations; no duplicate or read endpoint.')
 if len(sys.argv)==2: pathlib.Path(sys.argv[1]).write_text(json.dumps(rows))
