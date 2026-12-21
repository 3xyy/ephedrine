#!/usr/bin/env python3
"""Adds Ephedrine's hooks to Claude Code's and Codex's own config files, or takes them out.

  install_hooks.py claude add|remove <settings.json> <hook.sh> [<Claude Code version>]
  install_hooks.py codex  add|remove <config.toml> <hook.sh> [<codex binary>]
  install_hooks.py codex-hash <event_key> <command> <timeout>      (for the tests)

Called by `ephedrine setup`, `agents` and `uninstall`. Runs on the system's
Python 3.9. These files are the user's, so:
- only our own handlers are touched, found by the script they run;
- a file that isn't laid out as expected is left alone and named (exit 3);
- files are replaced whole, never rewritten in place, and not at all when
  nothing changes; the backup is the last version without our hooks;
- Codex must still load its config afterwards, or both files are put back.
"""
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile

OURS = "/.claude/ephedrine/hook.sh"
MARK = "# ephedrine-codex-hooks"


class Refused(Exception):
    pass


# ── Files ──

def read(path):
    """The file's text, or None if there isn't one. A BOM is dropped, as Claude Code does."""
    if not os.path.lexists(path):
        return None
    try:
        with open(path, encoding="utf-8-sig", newline="") as f:
            return f.read()
    except FileNotFoundError:
        raise Refused(f"{path} is a link to a file that isn't there")
    except (OSError, UnicodeDecodeError) as e:
        raise Refused(f"can't read {path} ({e.__class__.__name__})")


def write(path, text):
    """Replace the file in one step, through a link, keeping its permissions."""
    real = os.path.realpath(path)
    folder = os.path.dirname(real)
    if os.path.exists(real) and not os.access(real, os.W_OK):
        raise Refused(f"{path} is read-only")
    tmp = None
    try:
        os.makedirs(folder, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix=".ephedrine-", dir=folder)
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, os.stat(real).st_mode & 0o7777 if os.path.exists(real) else 0o600)
        os.replace(tmp, real)
    except OSError as e:
        if tmp and os.path.exists(tmp):
            os.unlink(tmp)
        raise Refused(f"can't write {path} ({e.strerror})")


def back_up(path, text):
    """Keep the last version without our hooks, and don't lose it to a later run."""
    copy = path + ".ephedrine-bak"
    has_ours = text is not None and (OURS in text or MARK in text)
    if text is not None and (not has_ours or not os.path.exists(copy)):
        write(copy, text)


def parse_json(path, text):
    if text is None or not text.strip():
        return {}
    try:
        data = json.loads(text)
    except ValueError:
        raise Refused(f"{path} isn't plain JSON (a comment, or a mistake in it?)")
    if not isinstance(data, dict):
        raise Refused(f"{path} isn't laid out as expected")
    return data


def hook_table(path, data):
    """data["hooks"] as {event: [group, ...]}, checked down to the handlers."""
    hooks = data.get("hooks")
    if hooks is None:
        hooks = {}
    if not isinstance(hooks, dict):
        raise Refused(f"the hooks in {path} aren't laid out as expected")
    for event, groups in hooks.items():
        if groups is None:
            hooks[event] = groups = []
        if not isinstance(groups, list) or not all(
                isinstance(g, dict) and isinstance(g.get("hooks") or [], list) for g in groups):
            raise Refused(f"the {event} hooks in {path} aren't laid out as expected")
    data["hooks"] = hooks
    return hooks


def is_ours(handler):
    return isinstance(handler, dict) and OURS in str(handler.get("command") or "")


def to_json(data):
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n"


# ── Claude Code ──

def claude_wanted(hook, version, hooks):
    """Event -> (matcher or None, command). Keep in step with claudeHookEvents (Setup.swift).

    PreToolUse gets a 2h lease: one long tool call (a build, a subagent) fires
    no hooks while it runs. PostToolUse/Stop shorten or clear it right after.
    SubagentStart/SubagentStop do the same per subagent, so a background agent
    still running after the main turn's Stop keeps the session busy."""
    wanted = {
        "UserPromptSubmit": (None, f"{hook} busy 300"),
        "PreToolUse": ("", f"{hook} busy 7200"),
        "PostToolUse": ("", f"{hook} busy 300"),
        "Stop": (None, f"{hook} idle"),
        "SessionEnd": (None, f"{hook} idle"),
        "SubagentStart": (None, f"{hook} busy 1800"),
        "SubagentStop": (None, f"{hook} busy 300"),
        "Notification": ("permission_prompt|elicitation_dialog|elicitation_url_dialog|quota_auto_resume_stale",
                         f"{hook} wait"),
    }
    # Newer events, only where Claude Code knows them: an older one opens every
    # session with a warning about an unknown event. Kept if we can't ask it.
    newer = {
        "PostToolUseFailure": ("", f"{hook} busy 300", (2, 1, 119)),   # else a failed call's marker stays till the turn ends
        "Interrupt": (None, f"{hook} idle", (2, 1, 335)),              # Esc; else the lease runs out
    }
    have = tuple(int(x) for x in version.split(".")) if version else None
    for event, (matcher, command, since) in newer.items():
        there = any(is_ours(h) for g in hooks.get(event, []) for h in g.get("hooks") or [])
        if (have >= since) if have else there:
            wanted[event] = (matcher, command)
    return wanted


def claude(mode, path, hook, version=""):
    text = read(path)
    data = parse_json(path, text)
    before = json.loads(text) if text and text.strip() else {}
    hooks = hook_table(path, data)
    wanted = claude_wanted(shlex.quote(hook), version, hooks) if mode == "add" else {}
    for event in list(hooks):
        groups = []
        for g in hooks[event]:
            matcher, command = wanted.get(event, (None, None))
            handlers = []
            for h in g.get("hooks") or []:
                if not is_ours(h):
                    handlers.append(h)          # someone's handler beside ours stays
                elif event in wanted and (g.get("matcher") or "") in ({"", "*"} if not matcher else {matcher}):
                    handlers.append(dict(h, type="command", command=command))   # ours stays where it is
                    del wanted[event]
            if handlers or not any(is_ours(h) for h in g.get("hooks") or []):
                groups.append(dict(g, hooks=handlers) if "hooks" in g else g)
        hooks[event] = groups
        if not groups:
            del hooks[event]
    for event, (matcher, command) in wanted.items():
        group = {"hooks": [{"type": "command", "command": command}]}
        if matcher is not None:
            group["matcher"] = matcher
        hooks.setdefault(event, []).append(group)
    if not hooks:
        del data["hooks"]
    if data != before and not (mode == "remove" and text is None):
        back_up(path, text)
        write(path, to_json(data))


# ── Codex ──
#
# Codex (0.179+) runs the same hook script: same events and fields as Claude
# Code, plus Interrupt for Esc. It reads hooks from ~/.codex/hooks.json or
# config.toml, and warns on every start when one user has both, so ours go in
# hooks.json if it's there (cmux puts its own there and keeps ours), else in
# config.toml. Either way they need the trust Codex asks for, or they wait for
# a review in /hooks. It's kept in config.toml by position:
#   [hooks.state."<file>:<event>:<group>:<handler>"]
#   trusted_hash = "sha256:…"   of the compact, key-sorted {"event_name", "hooks": [handler]}
# (codex-rs hooks/src/engine/discovery.rs hook_hash, config fingerprint.rs).
# So a handler of ours that's already in stays where it is, and when one goes,
# the trust of those behind it moves up with them.

# Event, its config key, the command's arguments, timeout (Codex caps
# SessionEnd and Interrupt at 3 s, and hashes the capped value). Keep in step
# with codexHookEvents (Sources/EphedrineCore/Setup.swift).
CODEX = [
    ("UserPromptSubmit", "user_prompt_submit", "busy 300 codex", 10),
    ("PreToolUse", "pre_tool_use", "busy 7200 codex", 10),
    ("PostToolUse", "post_tool_use", "busy 300 codex", 10),
    ("PermissionRequest", "permission_request", "wait codex", 10),
    ("Stop", "stop", "idle codex", 10),
    ("SessionEnd", "session_end", "idle codex", 3),
    ("Interrupt", "interrupt", "idle codex", 3),
    ("SubagentStart", "subagent_start", "busy 1800 codex", 10),
    ("SubagentStop", "subagent_stop", "busy 300 codex", 10),
]
KEY_OF = {event: key for event, key, _, _ in CODEX}

_part = r'(?:"(?:[^"\\]|\\.)*"|\'[^\']*\'|[A-Za-z0-9_-]+)'
HEADER = re.compile(r'^\s*(\[\[?)\s*(' + _part + r'(?:\s*\.\s*' + _part + r')*)\s*\]\]?\s*(?:#.*)?$')


def trust_hash(event_key, command, timeout):
    identity = {"event_name": event_key,
                "hooks": [{"async": False, "command": command, "timeout": timeout, "type": "command"}]}
    text = json.dumps(identity, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return "sha256:" + hashlib.sha256(text.encode()).hexdigest()


def toml_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def unquote(part):
    if part.startswith('"'):
        try:
            return json.loads(part)
        except ValueError:
            return part[1:-1]
    return part[1:-1] if part.startswith("'") else part


class Table:
    """One table of the file: its header line and the lines up to the next header."""
    def __init__(self, header, body):
        self.header, self.body = header, body
        m = HEADER.match(header) if header is not None else None
        self.array = bool(m) and m.group(1) == "[["
        self.names = [unquote(p) for p in re.findall(_part, m.group(2))] if m else []

    def says(self, needle):
        return any(needle in line for line in self.body)

    def set(self, key, value):
        """Set `key = value`, in place if it's there, else before the trailing blank lines and comments."""
        for i, line in enumerate(self.body):
            if re.match(r"\s*" + key + r"\s*=", line):
                self.body[i] = f"{key} = {value}"
                return
        self.body.insert(0, f"{key} = {value}")

    def rest(self):
        """What a removed table leaves behind: the lines after its keys, the user's own comments among them."""
        last = max([i for i, l in enumerate(self.body) if l.strip() and not l.strip().startswith("#")], default=-1)
        return self.body[last + 1:]


class Config:
    """config.toml as a list of tables, everything not ours kept byte for byte."""
    def __init__(self, text):
        self.tables = [Table(None, [])]
        for line in (text or "").split("\n"):
            if HEADER.match(line):
                self.tables.append(Table(line, []))
            else:
                self.tables[-1].body.append(line)

    def text(self):
        lines = []
        for t in self.tables:
            if t.header is not None:
                lines.append(t.header)
            lines += t.body
        return "\n".join(lines)

    def drop(self, table):
        i = self.tables.index(table)
        above, rest = self.tables[i - 1].body, table.rest()
        while rest and above and not rest[0].strip() and not above[-1].strip():
            rest.pop(0)
        above += rest
        del self.tables[i]

    def groups(self, event):
        """[[hooks.<event>]] tables with their [[hooks.<event>.hooks]] handlers."""
        out = []
        for t in self.tables:
            if t.array and t.names == ["hooks", event]:
                out.append((t, []))
            elif t.array and t.names == ["hooks", event, "hooks"] and out:
                out[-1][1].append(t)
        return out

    def trust(self):
        """{"<file>:<event>:<group>:<handler>": table}"""
        return {t.names[2]: t for t in self.tables if not t.array and len(t.names) == 3 and t.names[:2] == ["hooks", "state"]}

    def move_trust(self, moves):
        """Rename trust entries all at once: {old key: new key}."""
        found = [(t, moves[k]) for k, t in self.trust().items() if k in moves]
        for t, new in found:
            t.header = f"[hooks.state.{toml_str(new)}]"
            t.names[2] = new

    def inline_hooks(self):
        """Hooks written as `hooks = {…}`, `hooks.Stop = […]` or `[hooks]` with keys: [[hooks.X]] can't be added to those."""
        for t in self.tables:
            top, in_hooks = not t.names, t.names == ["hooks"]
            for line in t.body:
                if (top and re.match(r"\s*hooks\s*[.=]", line)) or (in_hooks and re.match(r"\s*[A-Z]\w*\s*[.=]", line)):
                    return True
        return False


def take_out(config, source, event, positions, handlers_in):
    """Keep others' trust on their hooks when ours at `positions` [(group, handler)] go.
    `handlers_in(group)` is how many handlers that group had."""
    key, moves, gone = KEY_OF[event], {}, set(positions)
    groups = max([int(k.rsplit(":", 2)[1]) for k in config.trust() if k.startswith(f"{source}:{key}:") and
                  re.search(r":\d+:\d+$", k)] + [g for g, _ in positions] + [-1]) + 1
    new_group = 0
    for g in range(groups):
        count = max(handlers_in(g), 1)
        left = [h for h in range(count) if (g, h) not in gone]
        for new_h, h in enumerate(left):
            old, new = f"{source}:{key}:{g}:{h}", f"{source}:{key}:{new_group}:{new_h}"
            if old != new:
                moves[old] = new
        if left:
            new_group += 1
    trust = config.trust()
    for g, h in positions:
        t = trust.get(f"{source}:{key}:{g}:{h}")
        if t:
            config.drop(t)
    config.move_trust(moves)


def codex(mode, path, hook, binary=""):
    folder = os.path.dirname(path)
    hooks_json = os.path.join(folder, "hooks.json")
    text, json_text = read(path), read(hooks_json)
    config = Config(text)
    data = None if json_text is None else parse_json(hooks_json, json_text)
    if json_text is not None and not json_text.strip():
        raise Refused(f"{hooks_json} is empty")
    events = None if data is None else hook_table(hooks_json, data)
    command = shlex.quote(hook)
    keep = mode == "add"
    if keep and events is None and config.inline_hooks():
        raise Refused(f"{path} has its hooks written inline, which can't be added to safely")

    # The begin/end lines of early 1.3.5 builds: Codex put its own tables between them.
    for t in config.tables:
        body = []
        for l in t.body:
            if l.strip().startswith(MARK) and (not keep or re.match(MARK + r" (begin|end)", l.strip())):
                if body and not body[-1].strip():
                    body.pop()   # the blank line we put above it
            else:
                body.append(l)
        t.body = body

    added = []
    for event, key, args, timeout in CODEX:
        run, trusted = f"{command} {args}", trust_hash(key, f"{command} {args}", timeout)
        # Early 1.3.5 builds used 10 s for SessionEnd and Interrupt too.
        ever_trusted = {trust_hash(key, f"{command} {args}", t) for t in (3, 10)}

        # In config.toml: ours stay put unless hooks.json is where hooks live now.
        groups = config.groups(event)
        mine = [(g, h) for g, (_, handlers) in enumerate(groups) for h, t in enumerate(handlers) if t.says(OURS)]
        stay = mine[0] if keep and events is None and mine else None
        goes = [p for p in mine if p != stay]
        if goes:
            take_out(config, path, event, goes, lambda g: len(groups[g][1]) if g < len(groups) else 1)
            for g, (head, handlers) in enumerate(groups):
                for h, t in enumerate(handlers):
                    if (g, h) in goes:
                        config.drop(t)
                if handlers and all((g, h) in goes for h in range(len(handlers))) and not any(
                        l.strip() and not l.strip().startswith("#") for l in head.body):
                    config.drop(head)
        source, place = path, stay
        if stay:
            table = groups[stay[0]][1][stay[1]]
            table.set("timeout", timeout)
            table.set("command", toml_str(run))
            place = (stay[0] - len({g for g, h in goes if g < stay[0] and len(groups[g][1]) == 1}), stay[1])

        # In hooks.json, the same.
        if events is not None:
            source, place = hooks_json, None
            groups = events.get(event, [])
            sizes = [len(g.get("hooks") or []) for g in groups]
            mine = [(g, h) for g, group in enumerate(groups) for h, x in enumerate(group.get("hooks") or []) if is_ours(x)]
            stay = mine[0] if keep and mine else None
            goes = [p for p in mine if p != stay]
            if goes:
                take_out(config, hooks_json, event, goes, lambda g: sizes[g] if g < len(sizes) else 1)
                for g, group in enumerate(groups):
                    group["hooks"] = [x for h, x in enumerate(group.get("hooks") or []) if (g, h) not in goes]
                emptied = {g for g, _ in goes if not groups[g]["hooks"]}
                events[event] = [group for g, group in enumerate(groups) if g not in emptied]
                if not events[event]:
                    del events[event]
            if keep:
                handler = {"type": "command", "command": run, "timeout": timeout}
                if stay:
                    groups[stay[0]]["hooks"][stay[1]] = handler
                    place = (stay[0] - len({g for g, _ in goes if g < stay[0] and not groups[g]["hooks"]}), stay[1])
                else:
                    events.setdefault(event, []).append({"hooks": [handler]})
                    place = (len(events[event]) - 1, 0)
        elif keep and not place:
            place = (len(config.groups(event)), 0)
            added.append(("hook", [f"[[hooks.{event}]]", f"[[hooks.{event}.hooks]]", 'type = "command"',
                                   f"command = {toml_str(run)}", f"timeout = {timeout}"]))
        name = f"{source}:{key}:{place[0]}:{place[1]}" if keep else None
        trust = config.trust()
        for k, t in trust.items():   # our old entries, of a place we're no longer in
            if k != name and any(t.says(h) for h in ever_trusted):
                config.drop(t)
        if keep:
            if name in trust:            # ours, or left by a hook that was here before
                trust[name].set("trusted_hash", toml_str(trusted))
            else:
                added.append(("trust", [f"[hooks.state.{toml_str(name)}]", f"trusted_hash = {toml_str(trusted)}"]))

    new = config.text().rstrip("\n")
    if added:
        if MARK not in new:
            added.insert(0, ("note", [MARK + " (written by `ephedrine setup`, which finds its own entries by what's in them)"]))
        added.sort(key=lambda a: ["note", "hook", "trust"].index(a[0]))
        new += ("\n\n" if new else "") + "\n\n".join("\n".join(lines) for _, lines in added)
    new = new + "\n" if new else ""
    new_json = None if data is None or data == json.loads(json_text) else to_json(data)
    if mode == "remove" and text is None:
        new = None

    changes = [(p, old, n) for p, old, n in ((hooks_json, json_text, new_json), (path, text, new)) if n is not None and n != old]
    done = []
    try:
        for p, old, n in changes:
            back_up(p, old)
            write(p, n)
            done.append((p, old))
        if keep and changes and binary:
            loads(binary)
    except Refused:
        for p, old in done:
            if old is None:
                os.unlink(p)
            else:
                write(p, old)
        raise


def loads(binary):
    """Codex refuses to start at all on a config it can't parse: ask it."""
    try:
        r = subprocess.run([binary, "features", "list"], stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return   # can't ask, and nothing says it's wrong
    if r.returncode != 0:
        why = (r.stderr.decode("utf-8", "replace").strip().splitlines() or [""])[-1]
        raise Refused(f"Codex couldn't load its config with the hooks in ({why[:160]}), so it was put back as it was")


def main(a):
    if a[0] == "codex-hash":
        print(trust_hash(a[1], a[2], int(a[3])))
        return 0
    try:
        {"claude": claude, "codex": codex}[a[0]](*a[1:])
    except Refused as e:
        print(f"ephedrine: {e}.", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
