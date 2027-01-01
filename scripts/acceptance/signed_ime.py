"""System Pinyin with TextEdit control, isolated Actions Mac and sealed shipping app."""
import json,os,pathlib,subprocess

def adapt(version,build):
    script = pathlib.Path('probe-ime.sh')
    if script.exists():
        probe = script.read_text()
        if tuple(map(int, version.split('.'))) >= (0, 0, 20):
            # Keep the pinned blobs and their startup hash checks intact. Only
            # navigation changed when the single-window UI shipped in 0.0.20.
            import shutil
            routed = pathlib.Path('audit-020')
            shutil.copytree('audit', routed)
            ui = (routed / 'ui.sh').read_text()
            ime = (routed / 'ime.sh').read_text()
            ui = ui.replace('press(@"main-nav-library"); press(@"settings-nav-tasksArchive")',
                            'press(@"main-go-back"); press(@"settings-nav-tasksArchive")')
            ui = ui.replace('!cleanClick(@"main-nav-library")||', '')
            ui = ui.replace('    if (press(@"main-nav-modules")) {',
                            '    press(@"main-go-back");\n    if (press(@"main-nav-modules")) {')
            ui = ui.replace('            cleanClick(@"main-nav-modules");',
                            '            cleanClick(@"main-go-back");\n            cleanClick(@"main-nav-modules");')
            ui = ui.replace('    if (press(@"main-nav-library")) {',
                            '    inventory();\n    if (elements[@"settings-nav-memoArchive"]) {')
            ime = ime.replace('go(@"main-nav-library");go(@"settings-nav-memoArchive");',
                              'go(@"settings-nav-memoArchive");')
            for name, source, expected in [('ui.sh', ui, '3e61cce581e924b1c1a216721842a0c81de75e55'), ('ime.sh', ime, '19a6e9df29dc572f3e06c8a4ffef5bd9a3775908')]:
                path = routed / name
                path.write_text(source)
                assert subprocess.check_output(['git', 'hash-object', path], text=True).strip() == expected
                assert probe.count('bash audit/' + name) == 1
                probe = probe.replace('bash audit/' + name, 'bash audit-020/' + name)
        assert probe.count('("0.0.13", "133")') == 1
        script.write_text(probe.replace('("0.0.13", "133")', repr((version, build)))
                               .replace('133 candidate', build + ' candidate'))

def run(case,u):
    u.hosted()
    case.prepare()
    case.start()
    root=pathlib.Path('pinyin').resolve()
    out=(case.work/'pinyin').resolve()
    out.mkdir()
    app=case.app.resolve()
    rev=case.args.expected_source
    u.require(subprocess.check_output(['git','-C',root,'rev-parse','HEAD'],text=True).strip()=='4a06799f810e883052666b0f5591db9ca3acbe90','Unpinned IME observer')
    env=dict(os.environ,USAGE_SOURCE=rev,USAGE_VERSION='0.0.24',USAGE_BUILD='151',APP=str(app),OUT=str(out),RUNNER_ENVIRONMENT='github-hosted')
    for key in ('GH_TOKEN','GITHUB_TOKEN'):env.pop(key,None)
    cwd=pathlib.Path.cwd()
    try:
        os.chdir(root)
        adapt('0.0.24','151')
        r=subprocess.run(['bash','probe-ime.sh'],env=env,timeout=470)
    finally:os.chdir(cwd)
    for name in ['ime-summary.json','ime/ime-events.jsonl','ime.log','setup.log']:
        p=out/name
        if p.is_file(): (case.output/p.name).write_bytes(p.read_bytes())
    result=json.loads((out/'ime-summary.json').read_bytes())
    u.require(not r.returncode and result['passed'] and not result['failures'] and result['source']==rev,'System composition or restart mismatch')
    case.passed('systemPinyinAndTextEdit',firstClick=result['firstClickFocus'])
    case.active_identity=case.observe_pid(app)
    case.terminate('pinyin-final')
    case.receipt.update(status='PASS_SCOPED_IME',scope='System Pinyin, TextEdit, search handoff, document readback in a fresh process.')
