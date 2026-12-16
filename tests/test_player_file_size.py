"""The player master is read as the small CSV, a few columns only. The full parquet cost about 500 MB of memory."""
import unittest
from unittest import mock

import pandas as pd

from engine import data


class PlayerStatusReadTests(unittest.TestCase):
    def test_reads_only_the_three_columns_from_the_small_file(self):
        frame = pd.DataFrame({"gsis_id": ["00-1", None], "display_name": ["A", "B"], "status": ["ACT", "RET"]})
        with mock.patch.object(data, "_disk_cached", lambda kind, key, fetch, force=False: fetch()), \
                mock.patch.object(data.pd, "read_csv", return_value=frame) as read:
            got = data.load_player_status()
        read.assert_called_once_with(data.PLAYERS_CSV, usecols=["gsis_id", "display_name", "status"])
        self.assertTrue(data.PLAYERS_CSV.endswith(".csv.gz"))
        self.assertEqual(list(got["gsis_id"]), ["00-1"])
