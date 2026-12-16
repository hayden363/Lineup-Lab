"""Rate limits count the real visitor, and only a signed-in one can force a data refresh."""
import os
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server


def _request(client, **headers):
    return mock.Mock(client=mock.Mock(host=client), headers=headers)


class ClientAddress(unittest.TestCase):
    def test_on_render_the_address_cloudflare_wrote_wins(self):
        with mock.patch.dict(os.environ, {"RENDER": "true"}):
            got = server.security.client_ip(_request("203.0.113.9", **{"cf-connecting-ip": "198.51.100.7"}))
        self.assertEqual(got, "198.51.100.7")

    def test_off_render_the_header_is_ignored(self):
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("RENDER", None)
            got = server.security.client_ip(_request("127.0.0.1", **{"cf-connecting-ip": "198.51.100.7"}))
        self.assertEqual(got, "127.0.0.1")

    def test_a_missing_or_junk_header_falls_back(self):
        with mock.patch.dict(os.environ, {"RENDER": "true"}):
            for headers in ({}, {"cf-connecting-ip": "not-an-address"}):
                self.assertEqual(server.security.client_ip(_request("203.0.113.9", **headers)), "203.0.113.9")


class Limits(unittest.TestCase):
    def setUp(self):
        for p in (mock.patch.dict(os.environ, {"RENDER": "true"}), mock.patch.dict(server._LAST_REFRESH, {"at": 0.0})):
            p.start()
            self.addCleanup(p.stop)
        server._RATE_BUCKETS.clear()
        self.addCleanup(server._RATE_BUCKETS.clear)
        self.addCleanup(server.app.dependency_overrides.clear)
        self.client = TestClient(server.app, raise_server_exceptions=False)
        self.load = mock.patch.object(server, "load_bundle", return_value={"season": 2026}).start()
        self.addCleanup(mock.patch.stopall)

    def sign_in(self):
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 1}

    def refresh(self, real="198.51.100.7", forged="203.0.113.1"):
        return self.client.post("/api/refresh", headers={"cf-connecting-ip": real, "x-forwarded-for": forged})

    def test_signed_out_cannot_refresh(self):
        with mock.patch.object(server, "current_user", return_value=None):
            self.assertEqual(self.refresh().status_code, 401)
        self.load.assert_not_called()

    def test_a_new_forged_address_does_not_buy_a_new_bucket(self):
        self.sign_in()
        codes = [self.refresh(forged=f"203.0.113.{n}").status_code for n in range(4)]
        self.assertEqual(codes, [200, 200, 200, 429])

    def test_two_visitors_behind_the_same_proxy_do_not_share_a_bucket(self):
        self.sign_in()
        for _ in range(3):
            self.refresh()
        self.assertEqual(self.refresh(real="198.51.100.8").status_code, 200)

    def test_data_is_fetched_once_however_many_ask(self):
        self.sign_in()
        self.assertEqual(self.refresh().json(), {"status": "refreshed", "season": 2026})
        self.refresh(real="198.51.100.8")
        self.assertEqual([c.kwargs for c in self.load.call_args_list], [{"force": True}, {"force": False}])


if __name__ == "__main__":
    unittest.main()
