"""News text cleanup: entities decoded, tags stripped, no mid-word cuts (audit a8)."""
import unittest

from engine import news


class NewsTextTests(unittest.TestCase):
    def test_entities_are_decoded_and_tags_stripped(self):
        self.assertEqual(news._clean_text("<p>Chase&#8217;s &amp; Burrow&nbsp;said</p>"), "Chase’s & Burrow said")

    def test_long_text_is_cut_at_a_word_edge_with_an_ellipsis(self):
        text = "alpha beta gamma delta epsilon"
        got = news._clean_text(text, 14)              # 14 chars would land inside "gamma"
        self.assertEqual(got, "alpha beta…")
        self.assertEqual(news._clean_text(text, 16), "alpha beta gamma…")   # exactly at a word edge
        self.assertEqual(news._clean_text(text, 100), text)

    def test_download_decodes_summary_and_title(self):
        xml = ('<?xml version="1.0"?><rss version="2.0"><channel><title>t</title><item><title>Chase &amp;#8217;s day</title>'
               '<link>http://l</link><description>He said &amp;#8220;hi&amp;#8221; to everyone</description></item></channel></rss>')
        from unittest import mock
        with mock.patch.object(news.requests, "get") as g:
            g.return_value.content = xml.encode(); g.return_value.raise_for_status = lambda: None
            got = news._download_feed("t", "http://feed")[0]
        self.assertNotIn("&#", got["summary"])
        self.assertNotIn("&#", got["title"])
        self.assertIn("“hi”", got["summary"])


if __name__ == "__main__":
    unittest.main()
