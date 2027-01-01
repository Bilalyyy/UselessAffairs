"""Supervisor checks without a model, audio libraries, network or production state."""
import runpy
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/voices/record.py"))
MemoryGuard = helper["MemoryGuard"]
MIB = 1024


class GuardTests(unittest.TestCase):
    def test_long_turns_prefer_sentences_then_clauses(self):
        chunks = helper["speech_chunks"]
        self.assertEqual(list(chunks("A vote. A pause, then silence.", 16)),
                         ["A vote.", "A pause,", "then silence."])
        self.assertEqual(list(chunks("The House sits.", 15)), ["The House sits."])
        self.assertEqual(list(chunks("“Agreed.” The chair rises.", 16)), ["“Agreed.”", "The chair rises."])

    def test_chunking_preserves_every_word_and_does_not_split_long_tokens(self):
        chunks = helper["speech_chunks"]
        for speech in ["The chair " * 48, "a" * 190 + "   is a word.", "A " + "b" * 200, ""]:
            parts = list(chunks(speech))
            self.assertEqual(" ".join(parts).split(), speech.split())
            self.assertTrue(all(part and (len(part) <= 110 or " " not in part) for part in parts))

    def test_supervisor_reports_only_fixed_failure_codes(self):
        run = helper["recording_exit"]
        for error, code in [(MemoryError(), 20), (helper["SwapPressure"](), 21),
                            (helper["SiteUnavailable"](), 22), (TimeoutError(), 23),
                            (BlockingIOError(), 24), (RuntimeError("private input"), 25), (None, 0)]:
            with self.subTest(code=code), patch.dict(run.__globals__, supervise=Mock(side_effect=error)):
                self.assertEqual(run("unused.mp3"), code)

    def test_child_allocation_failure_is_distinct_from_generic_synthesis_failure(self):
        run = helper["recording_exit"]
        for status, expected in [(20, 20), (1, 25), (-9, 25)]:
            with self.subTest(status=status), tempfile.TemporaryFile() as lock, patch(
                "subprocess.Popen"
            ) as launch, patch.dict(run.__globals__, LINUX=False, open=Mock(return_value=lock)):
                worker = launch.return_value.__enter__.return_value
                worker.poll.return_value = worker.wait.return_value = status
                self.assertEqual(run("unused.mp3"), expected)

    def test_stop_on_memory_pressure(self):
        guard = MemoryGuard(0)
        self.assertTrue(guard.check(160 * MIB, 1500 * MIB, 0))
        with self.assertRaises(MemoryError):
            guard.check(160 * MIB - 1, 0, 0)
        with self.assertRaises(MemoryError):
            guard.check(500 * MIB, 1500 * MIB + 1, 0)

    def test_isolated_reclaim_bursts_request_an_immediate_probe(self):
        guard = MemoryGuard(900 * MIB)
        for total, probe in [(900, False), (909, True), (909, False), (930, True), (931, True)]:
            self.assertEqual(guard.check(336 * MIB, 1105 * MIB, total * MIB), probe)

    def test_stops_on_large_sustained_or_accumulated_swap_and_counter_reset(self):
        for totals in ([48], [8, 16], [32, 32, 64, 64, 96], [1, 0]):
            with self.subTest(totals=totals):
                guard = MemoryGuard(0)
                for total in totals[:-1]:
                    guard.check(512 * MIB, 900 * MIB, total * MIB)
                with self.assertRaises(MemoryError):
                    guard.check(512 * MIB, 900 * MIB, totals[-1] * MIB)

    def test_probe_requires_a_fast_complete_successful_response(self):
        for status, elapsed, expected in [(200, 0.02, True), (200, 0.41, False), (503, 0.01, False)]:
            with patch("http.client.HTTPConnection") as client, patch("time.monotonic", side_effect=[0, elapsed]):
                client.return_value.getresponse.return_value.status = status
                self.assertEqual(helper["responsive"](), expected)
                client.return_value.close.assert_called_once()
        with patch("http.client.HTTPConnection") as client:
            client.return_value.getresponse.side_effect = TimeoutError()
            self.assertFalse(helper["responsive"]())
            client.return_value.close.assert_called_once()

    def test_failed_preflight_releases_the_lock_without_starting_inference(self):
        supervise = helper["supervise"]
        with tempfile.TemporaryFile() as lock, patch("subprocess.Popen") as launch, patch.dict(
            supervise.__globals__, LINUX=True, open=Mock(return_value=lock),
            counters=Mock(return_value={"MemAvailable": 159 * MIB}), swap_out_kib=Mock(return_value=0),
        ):
            with self.assertRaises(MemoryError):
                supervise("unused.mp3")
            self.assertTrue(lock.closed)
            launch.assert_not_called()

    def test_swap_burst_with_a_slow_site_kills_the_worker_before_the_next_tick(self):
        supervise = helper["supervise"]
        probe = Mock(side_effect=[True, False])
        readings = {"MemAvailable": 512 * MIB, "VmRSS": 800 * MIB}
        with tempfile.TemporaryFile() as lock, patch("subprocess.Popen") as launch, patch.dict(
            supervise.__globals__, LINUX=True, open=Mock(return_value=lock),
            counters=Mock(return_value=readings), swap_out_kib=Mock(side_effect=[0, 20 * MIB]),
            responsive=probe,
        ):
            worker = launch.return_value.__enter__.return_value
            worker.poll.return_value = None
            with self.assertRaisesRegex(RuntimeError, "site unavailable"):
                supervise("unused.mp3")
            self.assertEqual(launch.call_args.kwargs["env"]["MALLOC_MMAP_THRESHOLD_"], "131072")
            worker.kill.assert_called_once()
            worker.wait.assert_not_called()

    def test_pronunciation_follows_the_voice(self):
        language = helper["voice_language"]
        american = ("am_michael", "af_sarah")
        british = ("bm_daniel", "bf_emma", "bm_george", "bf_alice",
                   "bm_lewis", "bf_isabella", "bm_fable", "bf_lily")
        available = american + british
        for voice in american:
            self.assertEqual(language(voice, available), "en-us")
        for voice in british:
            self.assertEqual(language(voice, available), "en-gb")

    def test_unavailable_or_unsupported_voice_is_rejected(self):
        language = helper["voice_language"]
        with self.assertRaises(ValueError):
            language("af_sarah", ["am_michael"])
        with self.assertRaises(ValueError):
            language("unknown", ["unknown"])

    def test_linux_fields(self):
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "status"
            path.write_text("Name: python\nGroups:\nVmRSS: 123 kB\npswpout 456\n")
            self.assertEqual(helper["counters"](path), {"VmRSS": 123, "pswpout": 456})


if __name__ == "__main__":
    unittest.main()
