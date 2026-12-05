"""Checks for the helper scripts that do not need a device or a server.

    python -m unittest tools/test_tools.py
"""
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import e2e  # noqa: E402
import meminfo_sampler  # noqa: E402

DUMPSYS = """
** MEMINFO in pid 4010 [dev.exalt24.stillferry] **
                   Pss  Private  Private  SwapPss      Rss     Heap     Heap     Heap
                 Total    Dirty    Clean    Dirty    Total     Size    Alloc     Free
  Native Heap    37295    37272        0       21    38576    51824    42207     6221
        TOTAL   180305   159704    16468      164   267028    57778    45200     9182

 App Summary
                       Pss(KB)                        Rss(KB)
           Java Heap:     8528                          25160
         Native Heap:    37272                          38576
            Graphics:        0                              0
           TOTAL PSS:   180305            TOTAL RSS:   267028       TOTAL SWAP PSS:      164
"""


class MeminfoParse(unittest.TestCase):
    def test_reads_the_summary_lines(self):
        got = meminfo_sampler.parse(DUMPSYS)
        self.assertEqual(got["total_pss_kb"], 180305)
        self.assertEqual(got["java_heap_kb"], 8528)
        self.assertEqual(got["native_heap_kb"], 37272)
        self.assertEqual(got["graphics_kb"], 0)

    def test_no_process_gives_none(self):
        self.assertIsNone(meminfo_sampler.parse("No process found for: dev.exalt24.stillferry"))

    def test_table_total_is_the_fallback(self):
        got = meminfo_sampler.parse("        TOTAL   180305   159704\n")
        self.assertEqual(got["total_pss_kb"], 180305)


class ChecksumForms(unittest.TestCase):
    def test_base64_to_hex(self):
        # the server reports a SHA-1 in base64, the app and sha1sum use hex
        self.assertEqual(e2e.b64_to_hex("2jmj7l5rSw0yVb/vlWAYkK/YBwk="), "da39a3ee5e6b4b0d3255bfef95601890afd80709")


if __name__ == "__main__":
    unittest.main()
