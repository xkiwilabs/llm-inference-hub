"""Unit tests for litellm/hub_deprecation.py (stdlib only). Run: python3 -m unittest tests/test_hub_deprecation.py -v"""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "litellm"))

import hub_deprecation as hd  # noqa: E402

ALIASES = {"sunset": "2027-02-27", "aliases": {"small": "gemma-4-12b", "large": "gemma-4-26b-a4b"}}


class DeprecationTests(unittest.TestCase):
    def test_headers_small(self):
        self.assertEqual(
            hd.deprecation_headers("small", "gemma-4-12b", "2027-02-27"),
            {
                "Deprecation": "@1795737600",
                "Sunset": "Sat, 27 Feb 2027 00:00:00 GMT",
                "X-Hub-Deprecation": 'model "small" is retired on 2027-02-27; use "gemma-4-12b"',
            },
        )

    def test_legacy_alias_matches_only_old_names(self):
        self.assertEqual(hd.legacy_alias("small", ALIASES), "small")
        self.assertEqual(hd.legacy_alias("large", ALIASES), "large")
        for other in ("gemma-4-12b", "default", "Small", None, ""):
            self.assertIsNone(hd.legacy_alias(other, ALIASES), other)

    def test_load_aliases_missing_file(self):
        self.assertEqual(hd.load_aliases("/nonexistent/legacy-aliases.json"), {"sunset": "", "aliases": {}})

    def test_load_aliases_invalid_json(self):
        import tempfile
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            f.write("{not json")
        try:
            self.assertEqual(hd.load_aliases(f.name), {"sunset": "", "aliases": {}})
        finally:
            os.unlink(f.name)

    def test_sunset_override(self):
        self.assertEqual(hd.deprecation_headers("large", "x", "2027-03-31")["Sunset"], "Wed, 31 Mar 2027 00:00:00 GMT")

    def test_headers_for_request(self):
        self.assertEqual(hd.headers_for_request("gemma-4-12b", ALIASES), {})
        self.assertEqual(hd.headers_for_request("large", ALIASES)["X-Hub-Deprecation"],
                         'model "large" is retired on 2027-02-27; use "gemma-4-26b-a4b"')
        self.assertEqual(hd.headers_for_request("small", {"sunset": "", "aliases": {}}), {})


if __name__ == "__main__":
    unittest.main()
