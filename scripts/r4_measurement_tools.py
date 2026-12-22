"""Build an off-product measurement tool without letting SwiftPM rewrite the candidate's lock file."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def build(root, name, destination, *, tests=False):
    if name not in ("NearpaneQualificationTool", "NearpanePhysicalIssuer"):
        raise ValueError("Unknown R4 measurement tool")
    if destination.exists() or destination.is_symlink():
        raise ValueError("Choose a new output path")
    scratch = Path(tempfile.gettempdir()).resolve()
    with tempfile.TemporaryDirectory(prefix="nearpane-r4-tool-", dir=scratch) as directory:
        work = Path(directory)
        sources = work / "Sources"
        for target in (name, "NearpaneCore", "WindowGeometryCore"):
            shutil.copytree(root / "Sources" / target, sources / target)
        extra = ""
        if tests:
            if name != "NearpanePhysicalIssuer":
                raise ValueError("Unexpected issuer test target")
            shutil.copytree(root / "Tests/NearpanePhysicalIssuerTests", work / "Tests/NearpanePhysicalIssuerTests")
            extra = ',.testTarget(name:"NearpanePhysicalIssuerTests", dependencies:["NearpanePhysicalIssuer"])'
        (work / "Package.swift").write_text(
            '// swift-tools-version: 6.0\nimport PackageDescription\n'
            'let package = Package(name:"R4Measurement", platforms:[.macOS(.v14)], '
            'targets:[.target(name:"WindowGeometryCore"),.target(name:"NearpaneCore",dependencies:["WindowGeometryCore"]),'
            f'.executableTarget(name:"{name}", dependencies:["NearpaneCore"]){extra}])\n')
        args = ["/usr/bin/swift", "test" if tests else "build", "--disable-sandbox", "--build-system", "native", "-j", "4"]
        if tests:
            args.extend(["--disable-xctest","--enable-swift-testing"])
            developer = Path(subprocess.check_output(["/usr/bin/xcode-select","-p"], text=True).strip())
            frameworks = developer / "Library/Developer/Frameworks"
            if (frameworks / "Testing.framework").is_dir():
                tools = Path(subprocess.check_output(["/usr/bin/xcrun","--find","swiftc"], text=True).strip()).parent
                args.extend(["-Xswiftc","-F","-Xswiftc",str(frameworks),"-Xlinker","-F","-Xlinker",str(frameworks),
                             "-Xlinker","-rpath","-Xlinker",str(frameworks),"-Xswiftc","-external-plugin-path",
                             "-Xswiftc",f"{tools}/../lib/swift/host/plugins/testing#{tools}/swift-plugin-server"])
        else:
            args.extend(["-c", "release", "--product", name])
        subprocess.run(args, cwd=work, check=True)
        config = "debug" if tests else "release"
        path = subprocess.check_output(["/usr/bin/swift","build","--disable-sandbox","--build-system","native","-c",config,"--show-bin-path"],
                                       cwd=work,text=True).strip()
        with (Path(path) / name).open("rb") as src, destination.open("xb") as dest:
            shutil.copyfileobj(src,dest)
            dest.flush()
            os.fsync(dest.fileno())
        destination.chmod(0o700)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("command",choices=["build-issuer","test-issuer"])
    cli.add_argument("output",type=Path)
    args = cli.parse_args()
    build(Path(__file__).resolve().parents[1],"NearpanePhysicalIssuer",args.output,tests=args.command == "test-issuer")
