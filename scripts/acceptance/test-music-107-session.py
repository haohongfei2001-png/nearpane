#!/usr/bin/env python3
"""Safety decisions only: no player, input, file capture or application is run."""
import copy
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('music107', Path(__file__).with_name('music-107-session.py'))
music = importlib.util.module_from_spec(spec)
spec.loader.exec_module(music)


class Music107ScopeTests(unittest.TestCase):
    def test_media_observation_uses_the_bound_installed_module(self):
        bound = '/owned-profile/generations/active/Nearpane/Modules/Installed/music/LyricTile.nearmodule/Contents/Resources/MediaRemote'
        session = {'app': '/original-host-without-adapter/Nearpane.app',
                   'mediaRemoteModule': {'mediaRemoteDirectory': bound}}
        with patch.object(music, 'run', return_value='[]') as run:
            self.assertEqual(music.remote(session, music.QQ), [])
        command = run.call_args.args[0]
        self.assertEqual(command[:3], ['/usr/bin/perl', bound + '/mediaremote-adapter.pl',
                                       bound + '/MediaRemoteAdapter.framework'])
        self.assertEqual(command[-1], '--bundle-id=' + music.QQ)

    def test_position_restore_requires_the_exact_paused_context(self):
        original = dict(process={'pid': 10, 'birthSeconds': 1}, state='paused', persistentID='owned-track',
                        currentPlaylistPersistentID='actual-current-list', volume=50, shuffle='false',
                        repeat='off', durationSeconds=90, positionSeconds=10)
        changed_position = dict(original, positionSeconds=40)
        self.assertTrue(music.may_restore(original, changed_position))
        self.assertFalse(music.inactive_music_unchanged(original, changed_position))
        self.assertTrue(music.inactive_music_unchanged(original, dict(original)))
        for field in (*music.PRESERVED, 'process', 'state'):
            changed = copy.deepcopy(changed_position)
            changed[field] = 'different'
            with self.subTest(field=field):
                self.assertFalse(music.may_restore(original, changed))

    def test_queued_stale_media_source_does_not_establish_a_live_player(self):
        state = dict(music={'process': {'pid': 10}}, qqProcesses=[{'pid': 20}],
                     globalMediaRemote={'bundleIdentifier': music.QQ, 'processIdentifier': 20})
        self.assertTrue(music.source_matches(state, 'qq'))
        self.assertFalse(music.source_matches(state, 'music'))
        state['qqProcesses'] = []
        self.assertFalse(music.source_matches(state, 'qq'))
        state['globalMediaRemote'] = {'unexpectedPayload': {}}
        self.assertFalse(music.source_matches(state, 'music'))

    def test_music_queue_navigation_and_unrelated_controls_are_not_supported(self):
        self.assertTrue(music.allowed_click('music', 'lyric-playback-toggle', None))
        self.assertTrue(music.allowed_click('qq', None, '下一首'))
        for source, identifier, description in [('music', None, '下一首'), ('music', None, 'Previous track'),
                                                 ('qq', 'delete-library', None), ('qq', None, 'Shuffle')]:
            with self.subTest(source=source, identifier=identifier, description=description):
                self.assertFalse(music.allowed_click(source, identifier, description))


if __name__ == '__main__':
    unittest.main()
