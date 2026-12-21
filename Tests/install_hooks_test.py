"""Tests for scripts/install_hooks.py (run by `swift test`, or: python3 Tests/install_hooks_test.py).
Most are configs a reviewer broke an earlier version with (2026-12-21)."""
import importlib.util, json, os, re, stat, tempfile, unittest

spec = importlib.util.spec_from_file_location("ih", os.environ.get("INSTALL_HOOKS") or os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "install_hooks.py"))
ih = importlib.util.module_from_spec(spec); spec.loader.exec_module(ih)
try:
    import tomllib
except ImportError:
    tomllib = None

HOOK = "/Users/x/.claude/ephedrine/hook.sh"


class Case(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.settings, self.toml, self.json = (os.path.join(self.dir, n) for n in ("settings.json", "config.toml", "hooks.json"))

    def put(self, path, text):
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(text if isinstance(text, str) else json.dumps(text))

    def get(self, path):
        with open(path, encoding="utf-8", newline="") as f:
            return f.read()

    def refuses(self, *args):
        with self.assertRaises(ih.Refused) as e:
            ih.claude(*args) if args[1] == self.settings else ih.codex(*args)
        return str(e.exception)


class Claude(Case):
    def add(self, version="2.1.354"):
        ih.claude("add", self.settings, HOOK, version)
        return json.loads(self.get(self.settings))["hooks"]

    def test_someone_elses_handler_beside_ours_stays(self):
        self.put(self.settings, {"model": "opus"})
        self.add()
        data = json.loads(self.get(self.settings))
        data["hooks"]["Stop"][0]["hooks"].append({"type": "command", "command": "afplay done.aiff"})
        data["hooks"]["Stop"].insert(0, {"hooks": [{"type": "command", "command": "first.sh"}]})
        self.put(self.settings, data)
        self.assertEqual(self.add()["Stop"], data["hooks"]["Stop"])
        ih.claude("remove", self.settings, HOOK)
        self.assertEqual(json.loads(self.get(self.settings)), {"model": "opus", "hooks": {"Stop": [
            {"hooks": [{"type": "command", "command": "first.sh"}]}, {"hooks": [{"type": "command", "command": "afplay done.aiff"}]}]}})

    def test_ours_under_a_matcher_that_isnt_ours_moves_out(self):
        self.put(self.settings, {"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [
            {"type": "command", "command": "lint.sh"}, {"type": "command", "command": HOOK + " busy 7200"}]}]}})
        groups = self.add()["PreToolUse"]
        self.assertEqual(groups[0], {"matcher": "Bash", "hooks": [{"type": "command", "command": "lint.sh"}]})
        self.assertEqual(groups[1], {"matcher": "", "hooks": [{"type": "command", "command": HOOK + " busy 7200"}]})

    def test_files_that_are_only_odd(self):
        for text in ("", "  \n", "\ufeff{}", '{"hooks": null}', '{"hooks": {"Stop": null}}', '{"hooks": {"Stop": [{"hooks": null}]}}',
                     '{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": null}]}]}}'):
            self.put(self.settings, text)
            self.assertTrue(any(ih.is_ours(h) for g in self.add()["Stop"] for h in g.get("hooks") or []), text)

    def test_files_that_cant_be_edited_are_left_alone(self):
        for text in ('{"a": 1} // note', "[]", '{"hooks": []}', '{"hooks": {"Stop": {}}}', '{"hooks": {"Stop": ["x"]}}'):
            self.put(self.settings, text)
            self.assertIn(self.settings, self.refuses("add", self.settings, HOOK))
            self.assertEqual(self.get(self.settings), text)
        self.assertEqual(os.listdir(self.dir), ["settings.json"])   # no backup, no temp file
        self.put(self.settings, "{}"); os.chmod(self.settings, 0o444)
        self.assertIn("read-only", self.refuses("add", self.settings, HOOK))
        os.unlink(self.settings); os.symlink(self.dir + "/gone.json", self.settings)
        self.assertIn("link", self.refuses("add", self.settings, HOOK))

    def test_a_link_stays_a_link_and_permissions_stay(self):
        real = os.path.join(self.dir, "dotfiles.json")
        self.put(real, '{"é": "ü"}'); os.chmod(real, 0o640); os.symlink(real, self.settings)
        self.add()
        self.assertTrue(os.path.islink(self.settings))
        self.assertEqual(stat.S_IMODE(os.stat(real).st_mode), 0o640)
        self.assertIn('"é": "ü"', self.get(real))

    def test_the_backup_is_the_file_without_ours(self):
        self.put(self.settings, '{"mine": 1}')
        self.add(); self.add("2.1.100"); self.add()
        self.assertEqual(self.get(self.settings + ".ephedrine-bak"), '{"mine": 1}')

    def test_nothing_is_written_when_nothing_changes(self):
        self.put(self.settings, "{}")
        self.add()
        os.utime(self.settings, (1, 1))
        self.add()
        self.assertEqual(os.stat(self.settings).st_mtime, 1)
        os.unlink(self.settings)
        ih.claude("remove", self.settings, HOOK)
        self.assertFalse(os.path.exists(self.settings))

    def test_a_home_with_a_space_is_quoted(self):
        ih.claude("add", self.settings, "/Users/a b/.claude/ephedrine/hook.sh", "")
        command = json.loads(self.get(self.settings))["hooks"]["Stop"][0]["hooks"][0]["command"]
        self.assertEqual(command, "'/Users/a b/.claude/ephedrine/hook.sh' idle")


class Codex(Case):
    def add(self, binary=""):
        ih.codex("add", self.toml, HOOK, binary)
        return self.check()

    def check(self):
        """Valid TOML with no table twice, and every one of our hooks trusted where it is. Returns the text."""
        text = self.get(self.toml)
        heads = [ih.Table(l, []) for l in text.split("\n") if ih.HEADER.match(l)]
        singles = [tuple(t.names) for t in heads if not t.array]
        self.assertEqual(len(singles), len(set(singles)), text)
        if tomllib:
            tomllib.loads(text)
        trust = {k: re.search(r'"(sha256:\w+)"', "\n".join(t.body)).group(1) for k, t in ih.Config(text).trust().items()}
        seen = 0
        for event, key, args, timeout in ih.CODEX:
            places = []
            if os.path.exists(self.json):
                for g, group in enumerate(json.loads(self.get(self.json))["hooks"].get(event, [])):
                    places += [(self.json, g, h) for h, x in enumerate(group["hooks"]) if ih.is_ours(x)]
            for g, (_, handlers) in enumerate(ih.Config(text).groups(event)):
                places += [(self.toml, g, h) for h, t in enumerate(handlers) if t.says(ih.OURS)]
            self.assertLessEqual(len(places), 1, event)
            for source, g, h in places:
                seen += 1
                self.assertEqual(trust.get(f"{source}:{key}:{g}:{h}"), ih.trust_hash(key, f"{HOOK} {args}", timeout), event)
        self.assertIn(seen, (0, len(ih.CODEX)))
        return text

    def other(self, command, key, source, group, handler=0):
        """Another tool's hook, trusted as Codex would."""
        return f'\n[hooks.state."{source}:{key}:{group}:{handler}"]\ntrusted_hash = "{ih.trust_hash(key, command, 5)}"\n'

    def test_hooks_added_after_ours_keep_their_trust(self):
        for use_json in (True, False):
            self.setUp()
            self.put(self.toml, "model = \"x\"\n")
            if use_json:
                self.put(self.json, {"hooks": {}})
            self.add()
            source = self.json if use_json else self.toml
            if use_json:
                data = json.loads(self.get(self.json))
                data["hooks"]["Stop"].append({"hooks": [{"type": "command", "command": "other.sh", "timeout": 5}]})
                self.put(self.json, data)
                extra = ""
            else:
                extra = '\n[[hooks.Stop]]\n[[hooks.Stop.hooks]]\ntype = "command"\ncommand = "other.sh"\ntimeout = 5\n'
            self.put(self.toml, self.get(self.toml) + extra + self.other("other.sh", "stop", source, 1))
            before = self.get(self.toml)
            self.assertEqual(self.add(), before)             # ours stay put, so does its
            ih.codex("remove", self.toml, HOOK)
            after = ih.Config(self.get(self.toml)).trust()
            self.assertEqual(list(after), [f"{source}:stop:0:0"])   # it moved up, and its trust with it
            self.assertTrue(after[f"{source}:stop:0:0"].says(ih.trust_hash("stop", "other.sh", 5)))

    def test_a_trust_entry_left_where_ours_goes_is_replaced(self):
        self.put(self.json, {"hooks": {}})
        self.put(self.toml, self.other("gone.sh", "stop", self.json, 0))
        text = self.add()
        self.assertEqual(text.count(":stop:0:0"), 1)

    def test_a_handler_the_user_put_beside_ours(self):
        self.put(self.toml, "")
        self.add()
        mine = '[[hooks.Stop.hooks]]\ntype = "command"\ncommand = "bell.sh"\ntimeout = 5\n'
        text = self.get(self.toml).replace(f'command = "{HOOK} idle codex"\ntimeout = 10\n', f'command = "{HOOK} idle codex"\ntimeout = 10\n\n' + mine, 1)
        self.put(self.toml, text + self.other("bell.sh", "stop", self.toml, 0, 1))
        self.assertIn(mine, self.add())
        ih.codex("remove", self.toml, HOOK)
        left = self.check()
        self.assertIn("[[hooks.Stop]]", left)
        self.assertIn(mine, left)
        self.assertIn(f'"{self.toml}:stop:0:0"', left)
        self.assertNotIn(ih.OURS, left)

    def test_hooks_written_inline_are_refused(self):
        for text in ('[hooks]\nStop = [{hooks = [{type = "command", command = "x"}]}]\n', 'hooks = {Stop = []}\n', "hooks.Stop = []\n"):
            self.put(self.toml, text)
            self.assertIn("inline", self.refuses("add", self.toml, HOOK))
            self.assertEqual(self.get(self.toml), text)
        self.put(self.json, {"hooks": {}})      # fine when hooks live in hooks.json
        self.add()

    def test_codex_not_loading_it_puts_both_files_back(self):
        codex = os.path.join(self.dir, "codex")
        self.put(codex, "#!/bin/sh\necho 'Error: duplicate key' >&2\nexit 1\n"); os.chmod(codex, 0o755)
        self.put(self.toml, "a = 1\n"); self.put(self.json, '{"hooks": {}}')
        self.assertIn("duplicate key", self.refuses("add", self.toml, HOOK, codex))
        self.assertEqual((self.get(self.toml), self.get(self.json)), ("a = 1\n", '{"hooks": {}}'))
        os.unlink(self.toml)
        self.refuses("add", self.toml, HOOK, codex)
        self.assertFalse(os.path.exists(self.toml))

    def test_moving_to_a_hooks_json_that_appeared(self):
        self.put(self.toml, "")
        self.add()
        self.put(self.json, {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "cmux.sh"}]}]}})
        text = self.add()
        self.assertNotIn("[[hooks.", text)
        self.assertIn(f'"{self.json}:stop:1:0"', text)
        self.assertNotIn(f'"{self.toml}:', text)

    def test_everything_else_stays_byte_for_byte(self):
        mine = ('# my notes\r\nmodel = "x"\n\n\n\n[projects."/app/[slug]"]\ntrust_level = "trusted"\n\n[tui]\nstatus = """\n\n\n[not a table]\n"""\n'
                'list = [\n  ["a"],\n  ["b"]\n]  # end\n')
        self.put(self.toml, mine)
        self.assertTrue(self.add().startswith(mine))
        self.put(self.toml, self.get(self.toml) + '# my last word\n\n[projects."/b/[id]"]\ntrust_level = "trusted"\n')
        self.add()
        ih.codex("remove", self.toml, HOOK)
        left = self.get(self.toml)
        self.assertTrue(left.startswith(mine), left)
        self.assertEqual(left[len(mine):], '\n# my last word\n\n[projects."/b/[id]"]\ntrust_level = "trusted"\n')

    def test_an_early_build_is_brought_up_to_date(self):
        old = "# ephedrine-codex-hooks begin (old)\n"
        for event, key, args, _ in ih.CODEX[:-1]:
            old += f'\n[[hooks.{event}]]\n[[hooks.{event}.hooks]]\ntype = "command"\ncommand = "{HOOK} {args}"\ntimeout = 10\n'
            old += f'\n[hooks.state."{self.toml}:{key}:0:0"]\ntrusted_hash = "{ih.trust_hash(key, f"{HOOK} {args}", 10)}"\n'
        self.put(self.toml, old + "\n[mcp_servers.foo]\ncommand = \"x\"\n# ephedrine-codex-hooks end\n")
        text = self.add()
        self.assertNotIn(" end", text); self.assertNotIn("begin", text)
        self.assertIn('[mcp_servers.foo]\ncommand = "x"\n', text)

    def test_a_disabled_hook_stays_disabled(self):
        self.put(self.toml, "")
        text = self.add()
        self.put(self.toml, text.replace(':stop:0:0"]\n', ':stop:0:0"]\nenabled = false\n'))
        self.assertIn("enabled = false", self.add())

    def test_trust_left_behind_by_a_hook_of_ours_that_is_gone(self):
        """Another tool rewrote the hooks; an early build trusted SessionEnd with 10 s."""
        left = "".join(f'[hooks.state."{self.toml}:session_end:{g}:0"]\ntrusted_hash = "{ih.trust_hash("session_end", HOOK + " idle codex", t)}"\n'
                       for g, t in ((4, 10), (5, 3)))
        self.put(self.toml, left)
        text = self.add()
        self.assertEqual(text.count(":session_end:"), 1)
        self.assertIn(":session_end:0:0", text)

    def test_a_home_with_a_space_is_quoted(self):
        ih.codex("add", self.toml, "/Users/a b/.claude/ephedrine/hook.sh")
        self.assertIn("command = \"'/Users/a b/.claude/ephedrine/hook.sh' idle codex\"", self.get(self.toml))

    def test_the_backup_and_no_needless_writes(self):
        self.put(self.toml, "a = 1\n"); self.put(self.json, '{ "hooks" : { } }')
        self.add(); self.add()
        self.assertEqual(self.get(self.toml + ".ephedrine-bak"), "a = 1\n")
        for p in (self.toml, self.json):
            os.utime(p, (1, 1))
        self.add()
        self.assertEqual([os.stat(p).st_mtime for p in (self.toml, self.json)], [1, 1])
        ih.codex("remove", self.toml, HOOK)
        self.assertEqual(self.get(self.toml), "a = 1\n")
        self.put(self.json, '{ "hooks" : { } }')
        ih.codex("remove", self.toml, HOOK)
        self.assertEqual(self.get(self.json), '{ "hooks" : { } }')   # nothing of ours: not even reformatted


if __name__ == "__main__":
    unittest.main(verbosity=1)
