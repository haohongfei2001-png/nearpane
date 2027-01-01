#!/usr/bin/env python3
"""Offline fixtures exercise real staging and transition checks without signing or publishing."""
import base64
from datetime import datetime, timedelta, timezone
from email.utils import format_datetime
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('transition', Path(__file__).with_name('check-update-transition.py'))
transition = importlib.util.module_from_spec(spec)
spec.loader.exec_module(transition)
feed = transition.appcast
release = feed.release


def rss(build, version, *, phase=None, pub=None, extra=''):
    stamp = format_datetime(pub or datetime.now(timezone.utc))
    signature = base64.b64encode(bytes(range(64))).decode()
    interval = f'<sparkle:phasedRolloutInterval>{phase}</sparkle:phasedRolloutInterval>' if phase is not None else ''
    return (f'<rss xmlns:sparkle="{feed.SPARKLE_NS}" version="2.0"><channel><item><pubDate>{stamp}</pubDate>'
            f'<sparkle:version>{build}</sparkle:version><sparkle:shortVersionString>{version}</sparkle:shortVersionString>'
            f'<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>{interval}{extra}'
            f'<enclosure url="{feed.PUBLIC_BASE}/Nearpane-{version}-{build}-arm64.zip" length="3" '
            f'sparkle:edSignature="{signature}"/></item></channel></rss>')


class RolloutTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.current = self.root / 'outgoing.xml'
        self.current.write_text(rss(release.BUILD - 1, '0.0.1'))
        self.hold = self.root / 'hold'
        self.candidate = self.root / 'candidate'
        self.build = self.root / 'release'
        self.candidate.mkdir()
        self.archive = f'Nearpane-{release.VERSION}-{release.BUILD}-arm64.zip'
        (self.candidate / self.archive).write_bytes(b'zip')

    def prepare(self, *, hold=False, mode=None, skip_interval=False):
        public = {'url': feed.PUBLIC_BASE + '/' + self.archive, 'byteCount': 3,
                  'sha256': feed.sha(self.candidate / self.archive), 'anonymousReadback': 'PASS'}
        report = {'decision': 'READY_FOR_PUBLIC_READBACK', 'sourceRevision': 'b'*40,
                  'artifacts': {self.archive: public}, 'acceptanceSHA256': 'a'*64}
        self.commands = []

        def simulated_tool(tools, tool, *args):
            self.commands.append((tool, args))
            if tool == 'generate_appcast':
                target = args[args.index('-o') + 1]
                seconds = None
                if '--phased-rollout-interval' in args and not skip_interval:
                    seconds = args[args.index('--phased-rollout-interval') + 1]
                target.write_text(rss(release.BUILD, release.VERSION, phase=seconds))

        with patch.object(feed.sys, 'platform', 'darwin'), patch.object(feed, 'verify_tools'), \
             patch.object(release, 'final_gate', return_value=report), patch.object(feed, 'verify_host_archive'), \
             patch.object(feed, 'public_host_asset', return_value=public), patch.object(feed, 'run_tool', simulated_tool):
            return feed.prepare_feed(self.hold if hold else self.build, self.root, self.root,
                                     candidate=None if hold else self.candidate,
                                     acceptance=None if hold else self.root / 'acceptance.json', rollout=mode)

    def test_default_daily_phase_and_readback(self):
        receipt = self.prepare()
        self.assertEqual(receipt['phasedRolloutInterval'], 86400)
        self.assertEqual([name for name, _ in self.commands], ['generate_appcast', 'sign_update', 'sign_update'])
        self.assertTrue(all('--verify' in args for _, args in self.commands[1:]))
        snapshot = self.root / 'readback.xml'
        snapshot.write_bytes((self.build / 'appcast.xml').read_bytes())
        result = transition.compare('release', self.current, self.build, readback=snapshot)
        self.assertEqual((result['rollout'], result['readback']), ('phased', 'MATCH'))
        snapshot.write_text('stale')
        with self.assertRaisesRegex(ValueError, 'Readback'):
            transition.compare('release', self.current, self.build, readback=snapshot)

    def test_explicit_urgent_release_no_phase(self):
        self.prepare(mode='immediate')
        self.assertNotIn('--phased-rollout-interval', self.commands[0][1])
        result = transition.compare('release', self.current, self.build)
        self.assertEqual((result['rollout'], result['readback']), ('immediate', 'NOT_CHECKED'))

    def test_generator_omitting_interval_blocks_output(self):
        with self.assertRaisesRegex(ValueError, 'interval'):
            self.prepare(skip_interval=True)
        self.assertFalse(self.build.exists())

    def test_hold_release_flags_do_not_mix(self):
        for hold, mode in [(True, 'phased'), (True, 'immediate'), (False, 'hold')]:
            with self.assertRaises(ValueError):
                self.prepare(hold=hold, mode=mode)
            self.assertFalse(self.commands)

    def test_rollout_rejects_bad_dates_duplicates_critical_or_wrong_interval(self):
        now = datetime.now(timezone.utc)
        for options in [{'pub': now - timedelta(days=1)}, {'pub': now + timedelta(hours=1)},
                        {'extra': '<sparkle:criticalUpdate/>'}, {'phase': 1},
                        {'extra': '<sparkle:phasedRolloutInterval>86400</sparkle:phasedRolloutInterval>'},
                        {'extra': '<pubDate>wrong</pubDate>'}, {'extra': '<sparkle:version>10</sparkle:version>'}]:
            self.current.write_text(rss(1, '0.0.1', **dict({'phase': 86400}, **options)))
            with self.assertRaises(ValueError):
                feed.validate_rollout(self.current, 'phased', now=now)

    def test_stop_and_recover_require_matched_snapshots_and_higher_build(self):
        self.prepare(hold=True, mode='hold')
        self.prepare()
        history = self.root / 'hold-report.json'
        hold_feed = self.hold / 'appcast.xml'
        history.write_text(json.dumps(transition.compare('hold', self.current, self.hold)))
        def recover():
            return transition.compare('recover', hold_feed, self.build, withdrawn=self.current, hold_report=history)
        self.assertEqual(recover()['rollout'], 'phased')
        with self.assertRaises(ValueError):
            transition.compare('release', hold_feed, self.build)
        with self.assertRaises(ValueError):
            transition.compare('recover', hold_feed, self.build)
        self.current.write_text(rss(release.BUILD, release.VERSION))
        with self.assertRaisesRegex(ValueError, 'history'):
            recover()
        history.write_text(json.dumps(transition.compare('hold', self.current, self.hold)))
        with self.assertRaisesRegex(ValueError, 'advance'):
            recover()
        self.current.write_text(rss(release.BUILD-1, '99.0.1'))
        with self.assertRaisesRegex(ValueError, 'advance'):
            transition.compare('release', self.current, self.build)

    def test_can_stop_a_malformed_outgoing_feed(self):
        self.current.write_text('corrupt')
        self.prepare(hold=True)
        self.assertEqual(transition.compare('hold', self.current, self.hold)['rollout'], 'hold')

    def test_verified_public_pins_and_distinct_private_feed_names(self):
        private = importlib.util.spec_from_file_location('private', Path(__file__).with_name('prepare-private-upgrade.py'))
        candidate = importlib.util.module_from_spec(private)
        private.loader.exec_module(candidate)
        runner = candidate.smoke
        self.assertEqual(runner.BASE_BUILD, '149')
        self.assertEqual(runner.FEED_NAME, f'private-upgrade-149-to-{release.BUILD}-appcast.xml')
        self.assertEqual(runner.MARKER, f'NP_PRIVATE_SIGNED_UPGRADE_149_TO_{release.BUILD}')
        self.assertEqual((runner.BASE_ASSET, runner.BASE_BYTES), (978671720, 189495948))
        self.assertEqual(runner.BASE_SHA, 'ecb907531c8305a53980ed60ea4f2ac7d355132658cd5c1351cab41e95ff719c')
        runner.select_baseline('147')
        self.assertEqual(runner.BASE_NAME, 'Nearpane-0.0.23-147-arm64.zip')
        runner.select_baseline('139')
        pin = json.loads((Path(__file__).resolve().parents[1] / 'docs/release/0.0.18/published-modules-pin.json').read_bytes())
        self.assertEqual((int(runner.BASE_BUILD), runner.BASE_SOURCE, runner.BASE_EXE),
                         (pin['hostBuild'], pin['sourceRevision'], pin['hostExecutableSHA256']))
        self.assertEqual(runner.BASE_ASSET, 913491320)
        self.assertEqual(runner.BASE_BYTES, 26375008)
        self.assertEqual(runner.BASE_NAME, 'Nearpane-0.0.18-139-arm64.zip')
        self.assertTrue(runner.FEED_NAME.startswith('private-upgrade-139-to-'))
        self.assertIn('_139_TO_', runner.MARKER)
        runner.select_baseline('140')
        pin = json.loads((Path(__file__).resolve().parents[1] / 'docs/release/0.0.19/published-modules-pin.json').read_bytes())
        self.assertEqual((int(runner.BASE_BUILD), runner.BASE_SOURCE, runner.BASE_EXE),
                         (pin['hostBuild'], pin['sourceRevision'], pin['hostExecutableSHA256']))
        self.assertEqual((runner.BASE_ASSET, runner.BASE_BYTES), (919661295, 146012671))
        self.assertEqual(runner.BASE_SHA, 'ef4593405817bb19b4b01d72c72da862cd69625a807037c61065c928260d0378')
        self.assertEqual(runner.BASE_NAME, 'Nearpane-0.0.19-140-arm64.zip')
        self.assertEqual(runner.FEED_NAME, f'private-upgrade-140-to-{release.BUILD}-appcast.xml')
        self.assertIn('_140_TO_', runner.MARKER)
        with self.assertRaises(ValueError):
            runner.select_baseline('latest')
        runner.select_baseline('136')
        self.assertTrue(runner.FEED_NAME.startswith('private-upgrade-136-to-'))

    def test_predecessor_must_match_all_rehearsals_and_recovery_cannot_skip_failures(self):
        self.prepare()
        self.current.write_text(rss(139, '0.0.18'))
        b = release.BUILD
        evidence = dict(sourceBuild=139, targetBuild=b, productSourceRevision='b'*40, productOutcome='PASS',
                        productionFeedChanged=False, signingPolicyChanged=False, forceTerminationUsed=False,
                        finishedAt='2026-12-22T00:00:00Z',
                        baseline=dict(source='24bb441600b13345165098d745dd059327728ec6', build=139,
                                      archiveSHA256='03bdb1653943d890a6736a118b539c445172b359437a79e9cd79c3364c173ac4',
                                      executableSHA256='d6967c92302d75c62a82d6de4661bf06ba26f8a69f4a8ee193c108d5e08516c7'),
                        target=dict(build=b, source='b'*40, archiveSHA256=feed.sha(self.candidate / self.archive)))
        evidence['checks'] = dict.fromkeys([
            'oldNormalExitAndWriterRelease', f'samePathExactNotarized{b}ReplacementAndDataPreserved',
            f'samePathExactNotarized{b}Replacement', 'updatedNormalOpenProfileAndNotebookReadback',
            'updatedNormalExitAndWriterRelease', 'realDownloadCancelPreservesPredecessorAndData',
            'realHTTP503PreservesPredecessorAndData', 'failedUpdateNormalExitAndWriterRelease',
            'failedUpdateNormalRestartAndNotebookReadback', 'realRetryAfterCancelAndHTTP503CompletesUpgrade'], 'PASS')
        paths = []
        for mode, suffix in [('immediate', '_IMMEDIATE'), ('on-quit', ''), ('recovery', '_IMMEDIATE_AFTER_CANCEL_AND_HTTP503')]:
            path = self.root / (mode + '.json')
            evidence.update(installMode=mode, status=f'PASS_REAL_SPARKLE_PRIVATE_139_TO_{b}' + suffix)
            path.write_text(json.dumps(evidence))
            paths.append(path)
        def check():
            return transition.compare('release', self.current, self.build, smoke=paths)
        self.assertEqual(check()['checkedUpgradeModes'], ['immediate', 'on-quit', 'recovery'])
        self.current.write_text(rss(136, '0.0.15'))
        with self.assertRaisesRegex(ValueError, 'different upgrade'):
            check()
        self.current.write_text(rss(139, '0.0.18'))
        evidence['checks']['realHTTP503PreservesPredecessorAndData'] = 'SKIP'
        paths[-1].write_text(json.dumps(evidence))
        with self.assertRaisesRegex(ValueError, 'Incomplete'):
            check()

    def test_refuse_changed_receipt_or_staged_bytes(self):
        self.prepare()
        path = self.build / 'appcast-verification.json'
        receipt = json.loads(path.read_bytes())
        for key, value in [('sourceRevision', ''), ('publicKey', 'other'), ('acceptanceSHA256', ''),
                           ('rollout', 'immediate'), ('signatureVerification', 'FAIL'), ('publicHostReadback', None)]:
            path.write_text(json.dumps(dict(receipt, **{key: value})))
            with self.assertRaises(ValueError):
                transition.compare('release', self.current, self.build)
        path.write_text(json.dumps(receipt))
        (self.build / 'appcast.xml').write_text(rss(release.BUILD, release.VERSION))
        with self.assertRaisesRegex(ValueError, 'receipt'):
            transition.compare('release', self.current, self.build)


if __name__ == '__main__':
    unittest.main()
