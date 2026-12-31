#!/usr/bin/python3
"""Exercise migration on copies prepared by the P5.2 fixture and the new signed Host."""
import argparse
import errno
import fcntl
import importlib.util
import json
import os
import resource
from pathlib import Path
import shutil
import signal
import sqlite3
import subprocess
import sys
import tempfile
import textwrap
import unittest
import uuid

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("migration", HERE / "profile-migration.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
upgrade_using_host = m.upgrade_staged_voice


def synthetic(name):
    root = Path(name).resolve(strict=True)
    session = root.parent
    if (root.name != "support" or session.parent != HERE.parent / "build/native-acceptance"
            or json.loads((session / "session.json").read_text())["session"].lower() != session.name):
        raise ValueError("A prepared, labeled synthetic native session is required")
    return root


class Transactions(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.base = Path(tempfile.mkdtemp(prefix="p53-transactions-", dir=ARGS.output)).resolve()
        m.validate_configuration = lambda root: m.validate_with_host(ARGS.host, root)
        m.upgrade_staged_voice = lambda root: upgrade_using_host(root, ARGS.host)
        cls.fingerprints = {str(path): m.digest(m.inventory(path)) for path in (ARGS.empty, ARGS.populated)}

    @classmethod
    def tearDownClass(cls):
        assert cls.fingerprints == {str(path): m.digest(m.inventory(path)) for path in (ARGS.empty, ARGS.populated)}
        print("Verified original signed fixture trees:", json.dumps(cls.fingerprints, sort_keys=True))

    def setUp(self):
        self.case = self.base / self._testMethodName
        self.case.mkdir()
        self.container = self.case / "Nearpane Alpha Profiles"
        self.first = str(uuid.uuid4())
        self.current = self.container / "generations" / self.first
        self.source = self.case / "Nearpane Alpha P5.2"
        shutil.copytree(ARGS.empty, self.current)
        shutil.copytree(ARGS.populated, self.source)
        (self.current / "profile.version").write_bytes(m.MARKER)
        self.initial = dict(format=1, active=self.first, imports={}, previous=None)
        m.put(self.container / "profile-index.json", self.initial)

    def apply(self, sections=m.SECTIONS, hook=lambda step: None):
        preview = m.preview(self.container, self.source, sections)
        with m.writer(self.container):
            return m.import_locked(self.container, self.source, sections, preview["token"], hook)

    def test_round_trip_and_duplicate(self):
        old = m.digest(m.inventory(self.source))
        result = self.apply()
        idx = m.index(self.container)
        self.assertEqual(result["active"], idx["active"])
        self.assertEqual(old, m.digest(m.inventory(self.source)))
        self.assertEqual(old, m.digest(m.inventory(self.container / "transactions" / idx["active"] / "source-backup")))
        self.assertEqual(m.domains.inspect_profile(m.generation(self.container, idx["active"]))["trayAssets"], 5)
        self.assertTrue(self.apply()["duplicate"])
        token = m.state(self.container)["rollbackToken"]
        with m.writer(self.container):
            restored = m.rollback_locked(self.container, token)
            with self.assertRaises(ValueError):
                m.rollback_locked(self.container, token)
        self.assertEqual(m.domains.inspect_profile(m.generation(self.container, restored["active"]))["trayAssets"], 0)
        self.assertTrue(m.generation(self.container, idx["active"]).exists())

    def test_empty_source_and_unselected_target(self):
        shutil.rmtree(self.source)
        shutil.copytree(ARGS.empty, self.source)
        self.assertEqual(m.domains.inspect_profile(m.generation(self.container, self.apply()["active"]))["voiceRecords"], 0)
        shutil.rmtree(self.source)
        shutil.copytree(ARGS.populated, self.source)
        g = m.generation(self.container, self.apply(["voice"])["active"])
        self.assertEqual((m.domains.inspect_profile(g)["voiceRecords"], m.domains.inspect_profile(g)["trayAssets"]), (1, 0))
        g = m.generation(self.container, self.apply(["tray"])["active"])
        self.assertEqual((m.domains.inspect_profile(g)["voiceRecords"], m.domains.inspect_profile(g)["trayAssets"]), (1, 5))

    def test_clock_survives_selective_import_and_invalid_zone_refuses_publication(self):
        sidecar = self.current / m.domains.CLOCK
        sidecar.write_text(json.dumps("Europe/Paris"))
        generation = m.generation(self.container, self.apply(["voice"])["active"])
        self.assertEqual(json.loads((generation / m.domains.CLOCK).read_bytes()), "Europe/Paris")
        self.assertEqual(m.domains.settings(generation)[0]["clockTimeZoneID"], "Europe/Paris")
        index = m.index(self.container)
        source = self.source / m.domains.CONFIG
        cfg = m.domains.obj(source)
        cfg["clockTimeZoneID"] = "Unknown/Invalid"
        m.put(source, cfg)
        with self.assertRaisesRegex(ValueError, "时区"):
            self.apply(["settings"])
        self.assertEqual(m.index(self.container), index)
        self.assertEqual(m.domains.obj(source), cfg)
        self.assertFalse(m.state(self.container)["needsRecovery"])

    def test_old_confirmation_rejected(self):
        token = m.preview(self.container, self.source, m.SECTIONS)["token"]
        cfg = self.source / m.domains.CONFIG
        cfg.write_bytes(cfg.read_bytes() + b" ")
        with m.writer(self.container), self.assertRaisesRegex(ValueError, "重新预览"):
            m.import_locked(self.container, self.source, m.SECTIONS, token)
        self.assertEqual(m.index(self.container), self.initial)
        self.assertFalse(m.state(self.container)["needsRecovery"])

    def test_lock_held_by_another_process(self):
        with m.writer(self.container):
            child = subprocess.run([sys.executable, "-I", "-B", str(HERE / "profile-migration.py"), "recover",
                                    "--container", str(self.container)], capture_output=True, check=False)
            self.assertNotEqual(child.returncode, 0)
            self.assertFalse(json.loads(child.stdout)["ok"])
        for rel in (m.domains.VOICE.parent / ".writer-lock", Path("Riftlet/instance.lock")):
            with (self.source / rel).open("rb") as f:
                fcntl.flock(f, fcntl.LOCK_EX)
                with self.assertRaisesRegex(ValueError, "写锁"):
                    self.apply()
        self.assertEqual(m.index(self.container), self.initial)

    def test_source_version_name_and_link_rejected(self):
        other = self.case / "Nearpane Alpha P5.1"
        self.source.rename(other)
        with self.assertRaisesRegex(ValueError, "身份不符"):
            m.preview(self.container, other, m.SECTIONS)
        other.rename(self.source)
        (self.source / "borrowed-media").symlink_to(self.current / "Riftlet/media", target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "链接"):
            self.apply()
        self.assertEqual(m.index(self.container), self.initial)

    def test_disk_full(self):
        def full(step):
            if step == "backups":
                raise OSError(errno.ENOSPC, "synthetic filesystem full")
        original = m.digest(m.inventory(self.source))
        with self.assertRaises(OSError):
            self.apply(hook=full)
        self.assertEqual(m.index(self.container), self.initial)
        self.assertEqual(original, m.digest(m.inventory(self.source)))
        self.assertFalse(m.state(self.container)["needsRecovery"])

    def test_kernel_file_write_refusal(self):
        token = m.preview(self.container, self.source, m.SECTIONS)["token"]
        original = m.digest(m.inventory(self.source))
        args = [sys.executable, "-I", "-B", str(Path(__file__).resolve()), "--limited-file",
                "--container", str(self.container), "--source", str(self.source), "--token", token,
                "--host", str(ARGS.host)]
        child = subprocess.run(args, capture_output=True)
        self.assertEqual(child.returncode, 0, child.stderr)
        self.assertEqual(child.stdout.strip(), str(errno.EFBIG).encode())
        self.assertEqual(original, m.digest(m.inventory(self.source)))
        self.assertEqual(m.index(self.container), self.initial)
        self.assertFalse(m.state(self.container)["needsRecovery"])

    def test_schema_incompatible(self):
        db = sqlite3.connect(self.source / m.domains.VOICE)
        db.execute("PRAGMA user_version=726")
        db.close()
        with self.assertRaisesRegex(ValueError, "数据库版本"):
            self.apply()
        self.assertEqual(m.index(self.container), self.initial)

    def test_missing_media(self):
        next((self.source / "Riftlet/media").iterdir()).unlink()
        with self.assertRaises((ValueError, OSError)):
            self.apply()
        self.assertEqual(m.index(self.container), self.initial)

    def test_real_kill_before_and_after_publication(self):
        for step in ("backups", "published-directory", "published-index"):
            previous = m.index(self.container)
            token = m.preview(self.container, self.source, m.SECTIONS)["token"]
            args = [sys.executable, "-I", "-B", str(Path(__file__).resolve()), "--crash", step,
                    "--container", str(self.container), "--source", str(self.source), "--token", token,
                    "--host", str(ARGS.host)]
            child = subprocess.run(args, capture_output=True)
            self.assertEqual(child.returncode, -signal.SIGKILL, child.stderr)
            self.assertTrue(m.state(self.container)["needsRecovery"])
            with m.writer(self.container):
                m.recover_locked(self.container)
                m.recover_locked(self.container)
            current = m.index(self.container)
            self.assertEqual(current == previous, step != "published-index")
            self.assertFalse(m.state(self.container)["needsRecovery"])
        self.assertEqual(m.domains.inspect_profile(m.generation(self.container, current["active"]))["trayAssets"], 5)

    def test_forged_journal_preserves_unrelated_generation(self):
        result = self.apply()
        orphan = str(uuid.uuid4())
        data = self.container / "generations" / orphan
        shutil.copytree(self.current, data)
        original = m.digest(m.inventory(data))
        m.put(self.container / "transaction.json", dict(next=orphan, prior=result["active"],
                                                       priorIndex=m.digest(m.index(self.container)), nonce=str(uuid.uuid4())))
        with m.writer(self.container), self.assertRaises(ValueError):
            m.recover_locked(self.container)
        self.assertEqual(m.digest(m.inventory(data)), original)
        self.assertTrue(m.state(self.container)["needsRecovery"])

    def test_rollback_corrupt_backup(self):
        generation = self.apply()["active"]
        backup = self.container / "transactions" / generation / "previous-backup"
        (backup / "profile.version").write_text("damaged")
        with m.writer(self.container), self.assertRaisesRegex(ValueError, "备份指纹"):
            m.rollback_locked(self.container, m.state(self.container)["rollbackToken"])
        self.assertEqual(m.index(self.container)["active"], generation)

    def test_guarded_rollback_cannot_displace_changes_after_install(self):
        idx = self.apply()
        active = m.generation(self.container, idx["active"])
        fingerprint = m.digest(m.inventory(active))
        token = m.state(self.container)["rollbackToken"]
        note = active / "after-install-test.txt"
        note.write_bytes(b"synthetic post-install edit")
        with m.writer(self.container), self.assertRaisesRegex(ValueError, "已有变化"):
            m.rollback_locked(self.container, token, fingerprint)
        self.assertEqual(m.index(self.container)["active"], idx["active"])
        self.assertFalse(m.state(self.container)["needsRecovery"])
        self.assertEqual(note.read_bytes(), b"synthetic post-install edit")
        # Identical bytes again, so the same expected digest can authorize rollback.
        note.unlink()
        with m.writer(self.container):
            result = m.rollback_locked(self.container, token, fingerprint)
        self.assertNotEqual(result["active"], idx["active"])

    def test_schema_upgrade_interruption_preserves_original_and_can_retry(self):
        shutil.rmtree(self.current)
        shutil.copytree(self.source, self.current)
        (self.current / "profile.version").write_bytes(m.MARKER)
        before = m.digest(m.inventory(self.current))
        self.assertEqual(m.safe_summary(self.current)["voiceSchema"], 5)
        def interrupt(step):
            if step == "published-directory":
                raise KeyboardInterrupt()
        with m.writer(self.container):
            with self.assertRaises(KeyboardInterrupt):
                m.upgrade_voice_locked(self.container, interrupt)
            self.assertEqual(m.index(self.container)["active"], self.first)
            m.recover_locked(self.container)
            upgraded = m.upgrade_voice_locked(self.container)
            repeat = m.upgrade_voice_locked(self.container)
        self.assertEqual(upgraded["active"], repeat["active"])
        self.assertEqual(m.safe_summary(m.generation(self.container, upgraded["active"]))["voiceSchema"], 6)
        self.assertEqual(m.digest(m.inventory(self.current)), before)

    def test_v6_text_import_keeps_paragraphs_manual_revision_and_draft(self):
        shutil.rmtree(self.current)
        shutil.copytree(self.source, self.current)
        (self.current / "profile.version").write_bytes(m.MARKER)
        with m.writer(self.container):
            result = m.upgrade_voice_locked(self.container)
        upgraded = m.generation(self.container, result["active"])
        with sqlite3.connect(upgraded / m.domains.VOICE) as db:
            db.execute("INSERT OR REPLACE INTO editing_drafts SELECT id,?,1 FROM recordings LIMIT 1", ("test edit",))
            db.execute("INSERT OR REPLACE INTO archive_draft_bases SELECT id,preferred_revision FROM recordings LIMIT 1")
        destination = self.case / "new-import"
        destination.mkdir()
        m.domains.import_profile(upgraded, destination, m.SECTIONS)
        with m.domains.snapshot(upgraded, m.domains.VOICE) as before, m.domains.snapshot(destination, m.domains.VOICE) as after:
            for table in ("transcript_timeline", "timeline_paragraphs", "timeline_settings", "natural_paragraph_schema",
                          "editing_drafts", "archive_draft_bases", "revisions"):
                query = "SELECT * FROM " + table + " ORDER BY rowid"
                self.assertEqual(list(before.execute(query)), list(after.execute(query)), table)

    def test_voice_service_extension_preserves_recovery_and_rejects_changed_triggers(self):
        active = m.generation(self.container, self.apply()["active"])
        bridge = HERE.parent / "Sources/NearpaneSaytileBridge/NearpaneAudioIntegrity.swift"
        ddl = textwrap.dedent(bridge.read_text().split('try db.script("""\n', 1)[1].split('"""', 1)[0])
        with sqlite3.connect(active / m.domains.VOICE) as db:
            db.executescript(ddl)
            record, = db.execute("SELECT id FROM recordings").fetchone()
            db.execute("INSERT INTO nearpane_audio_loss VALUES(?, 'truncated')", (record,))
            db.execute("UPDATE recordings SET last_error='采集已中断：测试。未确认的尾部不计入已保存范围。'")

        def verify_loss(root):
            with m.domains.snapshot(root, m.domains.VOICE) as voice:
                self.assertEqual(list(voice.execute("SELECT * FROM nearpane_audio_loss ORDER BY kind")),
                                 [(record, "interrupted"), (record, "truncated")])
                self.assertEqual(voice.execute("SELECT count(*) FROM chunks").fetchone(), (0,))
                self.assertEqual(voice.execute("SELECT count(*) FROM recording_cloud_authorizations").fetchone(), (0,))

        text = self.case / "text"
        text.mkdir()
        m.domains.import_profile(active, text, ["voice"], self.current)
        verify_loss(text)
        verify_loss(m.generation(self.container, self.apply(["tray"])["active"]))
        token = m.state(self.container)["rollbackToken"]
        with m.writer(self.container):
            restored = m.rollback_locked(self.container, token)
        verify_loss(m.generation(self.container, restored["active"]))

        with sqlite3.connect(text / m.domains.VOICE) as db:
            db.execute("DROP TRIGGER nearpane_audio_forget")
        with self.assertRaisesRegex(ValueError, "结构"):
            m.safe_summary(text)
        with sqlite3.connect(text / m.domains.VOICE) as db:
            db.execute("CREATE TRIGGER nearpane_audio_forget AFTER UPDATE OF deleted ON recordings "
                       "BEGIN DELETE FROM editing_drafts; END")
        with self.assertRaisesRegex(ValueError, "结构"):
            m.safe_summary(text)

    def test_schema_upgrade_refuses_an_unfinished_recording(self):
        shutil.rmtree(self.current)
        shutil.copytree(self.source, self.current)
        (self.current / "profile.version").write_bytes(m.MARKER)
        with sqlite3.connect(self.current / m.domains.VOICE) as db:
            db.execute("UPDATE recordings SET is_recording=1")
        before = m.digest(m.inventory(self.current))
        with m.writer(self.container), self.assertRaisesRegex(ValueError, "录音"):
            m.upgrade_voice_locked(self.container)
        self.assertEqual(m.index(self.container)["active"], self.first)
        self.assertEqual(m.digest(m.inventory(self.current)), before)

    def test_pending_window_recovery(self):
        path = self.source / "WorkRect"
        path.mkdir(exist_ok=True)
        (path / "manager.lock").touch()
        m.put(path / "management.json", dict(mode="off", pendingStop=True))
        original = m.digest(m.inventory(self.source))
        with self.assertRaisesRegex(ValueError, "恢复"):
            self.apply()
        self.assertEqual(original, m.digest(m.inventory(self.source)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--empty", type=synthetic)
    parser.add_argument("--populated", type=synthetic)
    parser.add_argument("--output", type=Path, default=HERE.parent / "build/verification/p53")
    parser.add_argument("--host", type=Path, required=True)
    parser.add_argument("--limited-file", action="store_true")
    parser.add_argument("--crash", choices=["backups", "published-directory", "published-index"])
    parser.add_argument("--container", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--token")
    ARGS = parser.parse_args()
    if ARGS.limited_file:
        signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
        resource.setrlimit(resource.RLIMIT_FSIZE, (16384, 16384))
        try:
            with m.writer(ARGS.container):
                m.import_locked(ARGS.container, ARGS.source, m.SECTIONS, ARGS.token)
        except OSError as error:
            print(error.errno)
        else:
            raise AssertionError("Expected kernel file size refusal")
    elif ARGS.crash:
        m.validate_configuration = lambda root: m.validate_with_host(ARGS.host, root)
        m.upgrade_staged_voice = lambda root: upgrade_using_host(root, ARGS.host)
        def interrupt(step):
            if step == ARGS.crash:
                os.kill(os.getpid(), signal.SIGKILL)
        with m.writer(ARGS.container):
            m.import_locked(ARGS.container, ARGS.source, m.SECTIONS, ARGS.token, interrupt)
    else:
        if not ARGS.empty or not ARGS.populated:
            parser.error("--empty and --populated must refer to prepared native fixtures")
        unittest.main(argv=[sys.argv[0]], verbosity=2)
