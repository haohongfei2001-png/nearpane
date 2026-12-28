"""Anonymous public download and normal Finder install on a clean disposable Mac."""
from pathlib import Path
from types import SimpleNamespace
import os, importlib.util, uuid, time
spec = importlib.util.spec_from_file_location("smoke", Path(__file__).with_name("public-000-install-smoke.py"))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
source = "f4367346a46922f7f3a110ff86d48797f13732e1"
expected = "7260b521b5bf866f185e280b52c0009ff771a19f64bfa021a7dea4c718490135"
class PublicInstall(m.Smoke):
    def acquire(self):
        name = "Nearpane-0.0.23-147-arm64.dmg"
        url = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-v0.0.23/" + name
        dmg = self.work / name
        self.run("download_public_147", ["/usr/bin/curl", "-q", "-fsSL", "--proto", "=https",
            "--proto-redir", "=https", "--retry", "2", "--max-time", "220", url, "-o", dmg], timeout=690)
        m.require(dmg.stat().st_size == 210947254 and m.digest(dmg)==expected, "Public DMG changed")
        q = "0083;" + format(int(time.time()),"x") + ";NearpaneCI;" + str(uuid.uuid4()).upper()
        self.run("add_test_download_quarantine", ["/usr/bin/xattr","-w","com.apple.quarantine",q,dmg])
        self.receipt.update(download=dict(url=url,sha256=expected,byteCount=dmg.stat().st_size,draft=False),
                            quarantine=dict(source="explicit_test_attribute_on_task_download_not_a_browser_download",downloadValue=q),
                            publicProbeSHA256=m.digest(Path(__file__)))
        self.receipt["checks"]["anonymousPublicAssetBytes"]="PASS"
        self.save()
        return dmg

if __name__ == "__main__":
    m.require(os.getenv("GITHUB_ACTIONS")=="true" and os.getenv("GITHUB_REPOSITORY")==m.REPOSITORY and
              os.getenv("RUNNER_ENVIRONMENT")=="github-hosted" and os.getenv("RUNNER_OS")=="macOS" and
              os.getenv("GITHUB_REF")=="refs/heads/qa/023-signed-lifecycle" and not os.getenv("CFFIXED_USER_HOME")
              and not any(k.startswith("NEARPANE_") for k in os.environ), "Requires isolated hosted Mac")
    test = PublicInstall(SimpleNamespace(expected_source=source,output=Path("build/public-147"),sha256=expected))
    try:
        test.execute()
    except Exception as e:
        test.receipt.update(status="BLOCKED" if isinstance(e,m.Blocked) else "FAIL",reason=str(e))
        raise
    finally:
        test.receipt.update(finishedAt=m.now(),activeOwnedProcessAtFinish=test.active_identity)
        test.save()
        print(test.receipt["status"])
