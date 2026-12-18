"""The Daily Drive typing helper (owner 2026-12-17): 3+ letters -> up to 4 spelling-tolerant names from EVERY name the
game accepts, never from the current prompt's answers. The matcher is pure JS (static/play-typeahead.js), run in node."""
import json
import os
import shutil
import subprocess
import unittest

from fastapi.testclient import TestClient

import server
from engine import daily_drive as dd
from engine import dd_names

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _r(p):
    with open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return f.read()


NAMES = ["Patrick Mahomes", "Aidan Hutchinson", "Xavier Hutchinson", "Steve Hutchinson", "DJ Wonnum", "Justin Jefferson",
         "Amon-Ra St. Brown", "Jaxon Smith-Njigba", "Ja'Marr Chase", "Kenneth Walker III", "Josh Allen", "Josh Jacobs",
         "Brian Robinson Jr.", "Tom Brady"]


def match(typed, names=NAMES, max_=4):
    pre = "global.window = global;"
    code = pre + _r("static/play-typeahead.js") + (
        "const names = %s; console.log(JSON.stringify(DDTypeahead.match(names, %s, %d)));" % (json.dumps(names), json.dumps(typed), max_))
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-800:])
    return json.loads(r.stdout)


class NamesEndpointTests(unittest.TestCase):
    def setUp(self):
        self.c = TestClient(server.app)

    def test_names_are_served_cached_and_deduped(self):
        r = self.c.get("/api/play/names")
        self.assertEqual(r.status_code, 200)
        self.assertIn("max-age=86400", r.headers["cache-control"])
        names = r.json()["names"]
        self.assertGreater(len(names), 3000)
        self.assertTrue(all(isinstance(n, str) for n in names))
        keys = [dd.norm_name(n) for n in names]
        self.assertEqual(len(keys), len(set(keys)), "one entry per player name")
        self.assertIn("DJ Wonnum", names)
        self.assertIn("Aidan Hutchinson", names)
        self.assertLess(len(json.dumps(names)), 200_000)             # names only: a small payload

    def test_names_only_and_not_one_prompts_answers(self):
        names = dd_names.all_names()
        self.assertTrue(all(isinstance(n, str) for n in names))
        self.assertNotIn("", names)
        # a rare, low-tier answer is in the list exactly like a famous one: the list can't hint at today's answers
        self.assertIn("Aaron Rodgers", names)
        self.assertIn("DJ Wonnum", names)

    def test_dedupe_keeps_one_spelling(self):
        names = dd_names.build()
        self.assertEqual(len([n for n in names if "wonnum" in n.lower()]), 1)

    def test_page_loads_the_helper_before_the_game(self):
        html = _r("static/play.html")
        self.assertLess(html.index("play-typeahead.js"), html.index('src="/play.js"'))
        self.assertEqual(self.c.get("/play-typeahead.js").status_code, 200)
        self.assertIn("DDTypeahead.attach", _r("static/play.js"))


@unittest.skipUnless(shutil.which("node"), "node is not installed")
class MatcherTests(unittest.TestCase):
    def test_needs_three_letters(self):
        self.assertEqual(match("hu"), [])
        self.assertEqual(match(" a "), [])
        self.assertTrue(match("hut"))

    def test_prefix_on_any_name_part(self):
        self.assertEqual(match("mahom"), ["Patrick Mahomes"])
        self.assertEqual(match("patr")[0], "Patrick Mahomes")
        self.assertEqual(match("josh")[:2], ["Josh Allen", "Josh Jacobs"])
        self.assertEqual(match("aidan hutch"), ["Aidan Hutchinson"])

    def test_at_most_four(self):
        many = ["Josh %s" % n for n in ("Allen", "Jacobs", "Gordon", "Dobbs", "Palmer", "Reynolds")]
        self.assertEqual(len(match("josh", many)), 4)
        self.assertEqual(len(match("josh", many, 2)), 2)

    def test_spelling_errors(self):
        self.assertIn("DJ Wonnum", match("wanham"))
        self.assertEqual(match("hutchinsen")[0], "Aidan Hutchinson")      # list order breaks the tie between the Hutchinsons
        self.assertIn("Justin Jefferson", match("jeferson"))
        self.assertIn("Patrick Mahomes", match("mahommes"))
        self.assertIn("Patrick Mahomes", match("mahoems"))                # swapped letters
        self.assertIn("Jaxon Smith-Njigba", match("smith njigba"))

    def test_folds_dots_hyphens_apostrophes_and_suffixes(self):
        self.assertEqual(match("jamarr"), ["Ja'Marr Chase"])
        self.assertEqual(match("amon ra"), ["Amon-Ra St. Brown"])
        self.assertEqual(match("kenneth walker"), ["Kenneth Walker III"])
        self.assertEqual(match("robinson jr"), ["Brian Robinson Jr."])

    def test_far_off_text_suggests_nothing(self):
        self.assertEqual(match("zzzzzz"), [])
        self.assertEqual(match("qwertyuiop"), [])

    def test_real_list_surfaces_the_examples(self):
        names = dd_names.all_names()
        self.assertIn("DJ Wonnum", match("wanham", names))
        self.assertIn("Aidan Hutchinson", match("hutchinsen", names))
        self.assertLessEqual(len(match("smi", names)), 4)


@unittest.skipUnless(shutil.which("node"), "node is not installed")
class DropdownTests(unittest.TestCase):
    """attach() drives a tiny fake DOM: keys, roles, and what Enter does."""
    HARNESS = r"""
global.window = global;
function el(tag){ return { tag, id:"", hidden:false, className:"", children:[], attrs:{}, listeners:{}, _text:"",
  setAttribute(k,v){this.attrs[k]=String(v)}, removeAttribute(k){delete this.attrs[k]}, getAttribute(k){return this.attrs[k]},
  addEventListener(t,f){(this.listeners[t]=this.listeners[t]||[]).push(f)},
  appendChild(c){this.children.push(c);return c}, removeChild(c){this.children=this.children.filter(x=>x!==c)},
  insertBefore(c){this.children.push(c);return c}, get lastChild(){return this.children[this.children.length-1]},
  set textContent(v){this._text=v; if(v==="")this.children=[]}, get textContent(){return this._text},
  getBoundingClientRect(){return {top:500,bottom:520}}, classList:{remove(){}} } }
global.document = { createElement: el, activeElement: null };
global.fetch = () => Promise.resolve({ ok:true, json:()=>Promise.resolve({names:%s}) });
"""

    def run_js(self, body):
        code = (self.HARNESS % json.dumps(NAMES)) + _r("static/play-typeahead.js") + body
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
        if r.returncode:
            raise AssertionError(r.stderr[-900:])
        return json.loads(r.stdout)

    SETUP = r"""
const input = el("input"); input.value = ""; input.disabled = false; input.form = el("form");
const dock = el("div"); const picked = [];
DDTypeahead.attach({input, dock, before: null, onPick: n => picked.push(n)});
const list = dock.children[0];
const fire = (t, e) => (input.listeners[t]||[]).forEach(f => f(e));
const key = k => { let prevented = false; fire("keydown", {key:k, preventDefault(){prevented = true}, stopPropagation(){}}); return prevented; };
const tick = () => new Promise(r => setTimeout(r, 10));
"""

    def test_roles_keys_and_pick(self):
        out = self.run_js(self.SETUP + r"""
(async () => {
  input.value = "hu"; fire("input"); await tick();
  const hiddenShort = list.hidden;
  input.value = "hutchinsen"; fire("input"); await tick();
  const shown = list.children.map(li => li._text), open = !list.hidden;
  const roles = [list.attrs.role, list.children[0].attrs.role, input.attrs["aria-expanded"]];
  key("ArrowDown"); const a1 = input.attrs["aria-activedescendant"], s1 = list.children[0].attrs["aria-selected"];
  key("ArrowUp"); const a2 = input.attrs["aria-activedescendant"];
  const enterNoPick = (key("Escape"), list.hidden);
  input.value = "hutchinsen"; fire("input"); await tick();
  const enterPlain = key("Enter");           // nothing highlighted: Enter is left to the form
  key("ArrowDown"); const enterPick = key("Enter");
  console.log(JSON.stringify({hiddenShort, shown, open, roles, a1, s1, a2, enterNoPick, enterPlain, enterPick, picked, value: input.value, closed: list.hidden}));
})();
""")
        self.assertTrue(out["hiddenShort"])
        self.assertTrue(out["open"])
        self.assertEqual(out["shown"][0], "Aidan Hutchinson")
        self.assertLessEqual(len(out["shown"]), 4)
        self.assertEqual(out["roles"], ["listbox", "option", "true"])
        self.assertTrue(out["a1"].endswith("-0"))
        self.assertEqual(out["s1"], "true")
        self.assertTrue(out["a2"].endswith("-%d" % (len(out["shown"]) - 1)))     # Up from the top wraps to the last
        self.assertTrue(out["enterNoPick"])                                      # Esc closed it
        self.assertFalse(out["enterPlain"])                                      # no highlight: Enter submits what was typed
        self.assertTrue(out["enterPick"])
        self.assertEqual(out["picked"], ["Aidan Hutchinson"])
        self.assertEqual(out["value"], "Aidan Hutchinson")
        self.assertTrue(out["closed"])

    def test_click_fills_and_closes(self):
        out = self.run_js(self.SETUP + r"""
(async () => {
  input.value = "mahom"; fire("input"); await tick();
  list.children[0].listeners.click[0]();
  console.log(JSON.stringify({picked, value: input.value, closed: list.hidden}));
})();
""")
        self.assertEqual(out["picked"], ["Patrick Mahomes"])
        self.assertEqual(out["value"], "Patrick Mahomes")
        self.assertTrue(out["closed"])

    def test_disabled_input_shows_nothing(self):
        out = self.run_js(self.SETUP + r"""
(async () => {
  input.disabled = true; input.value = "mahom"; fire("input"); await tick();
  console.log(JSON.stringify({closed: list.hidden}));
})();
""")
        self.assertTrue(out["closed"])


if __name__ == "__main__":
    unittest.main()
