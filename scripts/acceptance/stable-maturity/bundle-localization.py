#!/usr/bin/env python3
"""Check native undo naming with actual Host language metadata in cold processes.

The probe has no UI and does not change system preferences or the supplied app.
Only its process arguments select Chinese/English preferences. The English-only
control is a synthetic bundle, not a declaration of Nearpane language support.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

PROBE = r'''#import <Foundation/Foundation.h>
@interface Edit : NSObject
@property(copy) NSString *text;
@property(strong) NSUndoManager *history;
- (void)replace:(NSString *)text;
@end
@implementation Edit
- (void)replace:(NSString *)text {
    [[self.history prepareWithInvocationTarget:self] replace:self.text];
    self.text = text;
}
@end
int main(void) { @autoreleasepool {
    NSBundle *bundle = NSBundle.mainBundle;
    NSUndoManager *undo = [NSUndoManager new];
    undo.groupsByEvent = NO;
    NSString *emptyUndoTitle = undo.undoMenuItemTitle;
    NSString *emptyRedoTitle = undo.redoMenuItemTitle;
    Edit *edit = [Edit new]; edit.text = @"before"; edit.history = undo;
    [undo beginUndoGrouping]; [edit replace:@"after"];
    [undo setActionName:@"NP009"]; [undo endUndoGrouping];
    NSString *undoTitle = undo.undoMenuItemTitle;
    [undo undo]; NSString *afterUndo = edit.text;
    NSString *redoTitle = undo.redoMenuItemTitle;
    [undo redo];
    NSDictionary *result = @{
        @"declared": [bundle objectForInfoDictionaryKey:@"CFBundleLocalizations"] ?: @[],
        @"development": bundle.developmentLocalization ?: @"",
        @"preferred": bundle.preferredLocalizations,
        @"systemPreferred": NSLocale.preferredLanguages,
        @"undo": emptyUndoTitle,
        @"redo": emptyRedoTitle,
        @"undoAction": undoTitle, @"redoAction": redoTitle,
        @"afterUndo": afterUndo, @"afterRedo": edit.text
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
    [NSFileHandle.fileHandleWithStandardOutput writeData:data];
} return 0; }
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--info-plist", type=Path, required=True)
    parser.add_argument("--baseline-info", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("Native localization verification requires macOS")
    info_bytes = args.info_plist.read_bytes()
    current = plistlib.loads(info_bytes)
    baseline = plistlib.loads(args.baseline_info.read_bytes()) if args.baseline_info else dict(current)
    if args.baseline_info is None:
        baseline.pop("CFBundleLocalizations", None)
        baseline.pop("CFBundleDevelopmentRegion", None)
    english = dict(current, CFBundleLocalizations=["en"], CFBundleDevelopmentRegion="en")
    result = {"scope": "Host language metadata and native NSUndoManager; no application UI",
              "sourceInfoSHA256": hashlib.sha256(info_bytes).hexdigest(),
              "sourceVersion": current.get("CFBundleShortVersionString"),
              "sourceBuild": current.get("CFBundleVersion"),
              "baselineSourceRevision": baseline.get("NearpaneSourceRevision"),
              "baselineInfoSHA256": hashlib.sha256(args.baseline_info.read_bytes()).hexdigest()
                  if args.baseline_info else None,
              "sameBinary": True, "persistentPreferenceWrites": 0, "runs": []}
    with tempfile.TemporaryDirectory(prefix="nearpane-localization-") as temporary:
        root = Path(temporary)
        source = root / "probe.m"
        source.write_text(PROBE)
        executable = root / "probe"
        subprocess.run(["/usr/bin/xcrun", "clang", "-fobjc-arc", "-framework", "Foundation",
                        str(source), "-o", str(executable)], check=True)
        result["probeBinarySHA256"] = hashlib.sha256(executable.read_bytes()).hexdigest()
        for variant, metadata in (("baseline", baseline), ("current", current), ("english-control", english)):
            app = root / (variant + ".app")
            binary = app / "Contents/MacOS/LocalizationProbe"
            binary.parent.mkdir(parents=True)
            shutil.copy2(executable, binary)
            probe_info = dict(metadata, CFBundleExecutable=binary.name, CFBundlePackageType="APPL",
                              CFBundleIdentifier="com.holdsnow.nearpane.acceptance.localization." + variant)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(probe_info))
            for language, locale in (("zh-Hans-CN", "zh_CN"), ("en-US", "en_US")):
                receipt = json.loads(subprocess.check_output([str(binary), "-AppleLanguages", "(" + language + ")",
                                                              "-AppleLocale", locale], text=True))
                chinese = variant == "current"
                expected = ("撤销", "重做") if chinese else ("Undo", "Redo")
                receipt.update(variant=variant, requestedLanguage=language)
                receipt["passed"] = (
                    receipt["preferred"] == (["zh-Hans"] if chinese else ["en"])
                    and receipt["systemPreferred"] == [language]
                    and (receipt["undo"], receipt["redo"]) == expected
                    and receipt["undoAction"].startswith(expected[0]) and "NP009" in receipt["undoAction"]
                    and receipt["redoAction"].startswith(expected[1]) and "NP009" in receipt["redoAction"]
                    and receipt["afterUndo"] == "before" and receipt["afterRedo"] == "after")
                result["runs"].append(receipt)
    result["passed"] = all(item["passed"] for item in result["runs"])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"passed": result["passed"], "coldProcesses": len(result["runs"])}))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
