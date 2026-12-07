#!/bin/bash
# Run in a disposable GUI session with the candidate already open.
set -eu
: "${APP:?supply absolute candidate bundle path}"
: "${OUT:?supply writable evidence directory}"
mkdir -p "$OUT"
export OUT APP
OUT=$(cd "$OUT" && pwd)
APP=$(cd "$APP" && pwd)
tmp_dir=$(mktemp -d)
export AUDIT_XCT_ROOT="$tmp_dir"
trap 'rm -rf "$tmp_dir"' EXIT
python3 - <<'PY'
import json, os
from pathlib import Path
root=Path(os.environ['AUDIT_XCT_ROOT'])
proj=root/'Audit.xcodeproj'
scheme=proj/'xcshareddata'/'xcschemes'
scheme.mkdir(parents=True)
(proj/'project.pbxproj').write_text("""// !$*UTF8*$!
{
 archiveVersion = 1; classes = {}; objectVersion = 56; objects = {
  010000000000000000000001 = {isa=PBXProject; attributes={LastUpgradeCheck=1600; TargetAttributes={010000000000000000000003={TestTargetID=010000000000000000000002;};};}; buildConfigurationList=010000000000000000000020; compatibilityVersion="Xcode 14.0"; developmentRegion=en; hasScannedForEncodings=0; knownRegions=(en,Base); mainGroup=010000000000000000000004; productRefGroup=010000000000000000000005; projectDirPath=""; projectRoot=""; targets=(010000000000000000000002,010000000000000000000003); };
  010000000000000000000002={isa=PBXNativeTarget;buildConfigurationList=010000000000000000000021;buildPhases=(010000000000000000000010);buildRules=();dependencies=();name=AuditHost;productName=AuditHost;productReference=010000000000000000000006;productType="com.apple.product-type.application";};
  010000000000000000000003={isa=PBXNativeTarget;buildConfigurationList=010000000000000000000022;buildPhases=(010000000000000000000011);buildRules=();dependencies=(010000000000000000000012);name=AuditUI;productName=AuditUI;productReference=010000000000000000000007;productType="com.apple.product-type.bundle.ui-testing";};
  010000000000000000000004={isa=PBXGroup;children=(010000000000000000000008,010000000000000000000009,010000000000000000000005);sourceTree="<group>";};
  010000000000000000000005={isa=PBXGroup;children=(010000000000000000000006,010000000000000000000007);name=Products;sourceTree="<group>";};
  010000000000000000000006={isa=PBXFileReference;explicitFileType=wrapper.application;includeInIndex=0;path=AuditHost.app;sourceTree=BUILT_PRODUCTS_DIR;};
  010000000000000000000007={isa=PBXFileReference;explicitFileType=wrapper.cfbundle;includeInIndex=0;path=AuditUI.xctest;sourceTree=BUILT_PRODUCTS_DIR;};
  010000000000000000000008={isa=PBXFileReference;lastKnownFileType=sourcecode.swift;path=main.swift;sourceTree="<group>";};
  010000000000000000000009={isa=PBXFileReference;lastKnownFileType=sourcecode.swift;path=AuditUI.swift;sourceTree="<group>";};
  010000000000000000000010={isa=PBXSourcesBuildPhase;buildActionMask=2147483647;files=(010000000000000000000014);runOnlyForDeploymentPostprocessing=0;};
  010000000000000000000011={isa=PBXSourcesBuildPhase;buildActionMask=2147483647;files=(010000000000000000000015);runOnlyForDeploymentPostprocessing=0;};
  010000000000000000000012={isa=PBXTargetDependency;target=010000000000000000000002;targetProxy=010000000000000000000013;};
  010000000000000000000013={isa=PBXContainerItemProxy;containerPortal=010000000000000000000001;proxyType=1;remoteGlobalIDString=010000000000000000000002;remoteInfo=AuditHost;};
  010000000000000000000014={isa=PBXBuildFile;fileRef=010000000000000000000008;};
  010000000000000000000015={isa=PBXBuildFile;fileRef=010000000000000000000009;};
  010000000000000000000020={isa=XCConfigurationList;buildConfigurations=(010000000000000000000030);defaultConfigurationIsVisible=0;defaultConfigurationName=Debug;};
  010000000000000000000021={isa=XCConfigurationList;buildConfigurations=(010000000000000000000031);defaultConfigurationIsVisible=0;defaultConfigurationName=Debug;};
  010000000000000000000022={isa=XCConfigurationList;buildConfigurations=(010000000000000000000032);defaultConfigurationIsVisible=0;defaultConfigurationName=Debug;};
  010000000000000000000030={isa=XCBuildConfiguration;name=Debug;buildSettings={SDKROOT=macosx;MACOSX_DEPLOYMENT_TARGET=14.0;SWIFT_VERSION=5.0;CODE_SIGN_IDENTITY="-";CODE_SIGN_STYLE=Manual;ONLY_ACTIVE_ARCH=YES;CLANG_ENABLE_MODULES=YES;};};
  010000000000000000000031={isa=XCBuildConfiguration;name=Debug;buildSettings={PRODUCT_NAME="$(TARGET_NAME)";PRODUCT_BUNDLE_IDENTIFIER=org.nearpanea8.auditfixture;GENERATE_INFOPLIST_FILE=YES;};};
  010000000000000000000032={isa=XCBuildConfiguration;name=Debug;buildSettings={PRODUCT_NAME="$(TARGET_NAME)";PRODUCT_BUNDLE_IDENTIFIER=org.nearpanea8.auditui;GENERATE_INFOPLIST_FILE=YES;TEST_TARGET_NAME=AuditHost;};};
 };
 rootObject=010000000000000000000001;
}
""")
def ref(id,ex,name): return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{id}" BuildableName="{ex}" BlueprintName="{name}" ReferencedContainer="container:Audit.xcodeproj"/>'
host=ref('010000000000000000000002','AuditHost.app','AuditHost')
ui=ref('010000000000000000000003','AuditUI.xctest','AuditUI')
(scheme/'Audit.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">{host}</BuildActionEntry><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">{ui}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="NO"><Testables><TestableReference skipped="NO">{ui}</TestableReference></Testables></TestAction></Scheme>''')
(root/'main.swift').write_text('import AppKit\nNSApplication.shared.run()\n')
(root/'paths').write_text('let candidate = URL(fileURLWithPath: '+json.dumps(os.environ['APP'],ensure_ascii=False)+')\n')
PY
cat > "$tmp_dir/AuditUI.swift" <<'SWIFT'
import XCTest
import AppKit

final class AuditUI: XCTestCase {
    func record(_ text: String, _ name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func snapshot(_ target: XCUIApplication, _ name: String) throws {
        record(target.debugDescription, name + "-ui.txt")
        let shot = XCTAttachment(screenshot: target.screenshot())
        shot.name = name + ".png"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testAuditCandidate() throws {
        continueAfterFailure = false
        let dest = candidate.resolvingSymlinksInPath().standardizedFileURL
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == dest.path
        }
        guard let candidateProcess = running.first else { throw XCTSkip("Expected candidate is not running at exact bundle URL") }
        record("path=\(dest.path) pid=\(candidateProcess.processIdentifier)\n", "target.txt")
        let target = XCUIApplication(url: dest)
        target.activate()
        guard !candidateProcess.isTerminated else { throw XCTSkip("Initial candidate process terminated while activating") }
        try snapshot(target, "xcui-initial")

        var actions = [String]()
        func element(_ id: String) -> XCUIElement {
            target.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        @discardableResult func click(_ id: String) -> Bool {
            let e = element(id)
            guard e.exists, e.isEnabled, e.isHittable else {
                actions.append("unavailable " + id); record(actions.joined(separator: "\n"), "clicks.txt")
                return false
            }
            actions.append("begin " + id); record(actions.joined(separator: "\n"), "clicks.txt")
            e.click()
            Thread.sleep(forTimeInterval: 0.38)
            actions.append("click delivered " + id); record(actions.joined(separator: "\n"), "clicks.txt")
            return true
        }
        if click("main-nav-modules") {
            try snapshot(target,"xcui-modules")
            for suffix in ["tasks","files"] {
                let id = "module-enabled-com.holdsnow.nearpane." + suffix
                let e = element(id)
                if e.exists, String(describing: e.value ?? "") == "0" { _ = click(id) }
            }
        }
        if click("main-nav-settings") {
            for page in ["general","displays","dimensions","permissions","app"] {
                if click("settings-nav-" + page) { try snapshot(target,"xcui-" + page) }
            }
        }
        if click("main-nav-library") {
            for page in ["screenshotArchive","fileArchive","memoArchive","tasksArchive"] {
                if click("settings-nav-" + page) { try snapshot(target,"xcui-" + page) }
            }
            if click("tasks-add") {
                let editors = target.descendants(matching: .textView).matching(
                    NSPredicate(format: "identifier BEGINSWITH %@", "task-board-editor-"))
                if editors.count == 1 {
                    let editor = editors.element(boundBy: 0)
                    if editor.isHittable {
                        editor.click()
                        editor.typeText("A8-XCUITest")
                        let taskToggle = editor.identifier.replacingOccurrences(of:"editor-",with:"toggle-")
                        let before = String(describing: editor.value ?? "")
                        let toggleDelivered = click(taskToggle)
                        record("editor=\(editor.identifier) text=\(before) completionClicked=\(toggleDelivered)", "task-result.txt")
                        try snapshot(target,"xcui-task-after-edit")
                    }
                }
            }
        }
        record("end; initial candidate pid \(candidateProcess.processIdentifier) alive=\(!candidateProcess.isTerminated)", "finished.txt")
    }
}
SWIFT
cat "$tmp_dir/paths" >> "$tmp_dir/AuditUI.swift"
python3 - <<'PY'
import os, subprocess, sys
from pathlib import Path
root=Path(os.environ["AUDIT_XCT_ROOT"]); out=Path(os.environ["OUT"])
cmd=["/usr/bin/xcodebuild","-project",str(root/"Audit.xcodeproj"),"-scheme","Audit",
     "-configuration","Debug","-destination","platform=macOS","-derivedDataPath",str(root/"Derived"),
     "-resultBundlePath",str(out/"ui.xcresult"),"-parallel-testing-enabled","NO",
     "-test-timeouts-enabled","YES","-default-test-execution-time-allowance","150","test"]
with (out/"xcodebuild.log").open("w") as log:
    try: status=subprocess.run(cmd,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,timeout=300).returncode
    except subprocess.TimeoutExpired: status=124
print("XCTest status",status,flush=True)
print("\n".join((out/"xcodebuild.log").read_text(errors='replace').splitlines()[-24:]))
(out/"xcodebuild-status.txt").write_text(str(status)+"\n")
# Export using the workflow process, which owns the evidence directory. Bundles from failed tests retain partial steps.
bundle = out / "ui.xcresult"
if bundle.exists():
    attachments = out / "attachments"
    attachments.mkdir(exist_ok=True)
    with (out / "attachment-export.log").open("w") as log:
        exporter = subprocess.run(["/usr/bin/xcrun","xcresulttool","export","attachments",
            "--path",str(bundle),"--output-path",str(attachments)],stdout=log,stderr=subprocess.STDOUT)
    print("XCTest attachment export", exporter.returncode)
    if exporter.returncode and not status: status=exporter.returncode
sys.exit(status)
PY
