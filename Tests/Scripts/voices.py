"""Supervisor checks without a model, audio libraries, network or production state."""
import runpy
import tempfile
import unittest
from pathlib import Path

helper = runpy.run_path(str(Path(__file__).resolve().parents[2] / "Scripts/voices/record.py"))


class GuardTests(unittest.TestCase):
    def test_stop_on_memory_pressure(self):
        safe = helper["memory_safe"]
        self.assertTrue(safe(160 * 1024, 1500 * 1024, 16 * 1024))
        self.assertFalse(safe(160 * 1024 - 1, 0, 0))
        self.assertFalse(safe(500000, 1500 * 1024 + 1, 0))
        self.assertFalse(safe(500000, 0, 16 * 1024 + 1))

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
