from pathlib import Path
import json
import tempfile
import unittest
from zipfile import ZipFile

import lifecycle_donor as donor


class LifecycleDonorTests(unittest.TestCase):
    def test_original_acceptance_files_and_framework_aliases_are_exact(self):
        for defect in (None, "changedAlias", "missingSeal", "falseProduct", "badPath"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp).resolve()
                workspace = root / "workspace"
                for name in donor.BINDINGS + ("Contents/versioned", "Contents/workspaceOnly"):
                    path = workspace / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"workspace")
                (workspace / "Contents/alias").symlink_to("versioned")
                archive = root / "source.zip"
                with ZipFile(archive, "w") as z:
                    prefix = donor.BASE + donor.APP + "/"
                    for name in donor.BINDINGS + ("Contents/versioned", "Contents/alias"):
                        if defect == "missingSeal" and name == donor.BINDINGS[1]:
                            continue
                        value = b"actual deployed" if name.endswith(("versioned", "alias")) else name.encode()
                        z.writestr(prefix + name, b"wrong" if defect == "changedAlias" and name.endswith("alias") else value)
                    if defect == "badPath":
                        z.writestr(prefix + "Contents/../outside", b"wrong")
                    z.writestr(donor.BASE + "product-result.json", json.dumps({
                        "purpose": "product", "productScenario": "full", "actualR4Inputs": 17,
                        "reasonBeforeCleanup": "ordinaryGroupUnconfirmedAfterDesktopReveal",
                        "cleanup": defect != "falseProduct", "hostPID": 15, "hostBirth": 30,
                        "profile": "/original", "nonce": "session"}))
                if defect:
                    with self.assertRaises(ValueError):
                        donor.restore_original(archive, workspace, root / "restored")
                else:
                    files, subject = donor.restore_original(archive, workspace, root / "restored")
                    self.assertEqual(files[donor.BINDINGS[2]], donor.digest(root / "restored" / donor.BINDINGS[2]))
                    self.assertEqual(subject["hostPID"], 15)
                    self.assertTrue((root / "restored/Contents/alias").is_symlink())
                    self.assertFalse((root / "restored/Contents/workspaceOnly").exists())
