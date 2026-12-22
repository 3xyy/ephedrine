<p align="center">
  <img src="docs/icon.png" width="128" alt="Ephedrine icon: a coffee cup with Claude's spark as the steam">
</p>

<h1 align="center">Ephedrine</h1>

<p align="center">A menu bar app that keeps your Mac awake while Claude Code, Codex, OpenCode and other coding agents work, then lets it sleep once they're done and you've walked away.</p>

<p align="center">
<a href="https://github.com/3xyy/ephedrine/actions/workflows/ci.yml"><img src="https://github.com/3xyy/ephedrine/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<a href="https://github.com/3xyy/ephedrine/releases"><img src="https://img.shields.io/github/v/release/3xyy/ephedrine?color=blue" alt="Release"></a>
<a href="https://github.com/3xyy/homebrew-tap"><img src="https://img.shields.io/badge/homebrew-3xyy%2Ftap-FBB040?logo=homebrew&logoColor=white" alt="Homebrew"></a>
<a href="#install"><img src="https://img.shields.io/badge/macOS-14.4%2B-111111?logo=apple&logoColor=white" alt="macOS 14.4+"></a>
<a href="Package.swift"><img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9"></a>
<a href="LICENSE"><img src="https://img.shields.io/github/license/3xyy/ephedrine" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#features">Features</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#faq">FAQ</a>
</p>

<p align="center">
  <img src="docs/demo.webp" width="880" alt="Claude Code works while the Ephedrine menu says the Mac is awake, a notification says Claude needs an answer, and once it's done the Mac goes to sleep">
</p>

<p align="center">
  <img src="docs/menu.png" width="300" alt="The Ephedrine menu: a status card, your open sessions, usage bars for Claude and Codex, and the main actions">
  &nbsp;&nbsp;
  <img src="docs/settings.png" width="560" alt="The Lid closed pane in Settings">
</p>

## Why

I wanted to start a long Claude Code task, close the lid, and come back to finished work and a Mac that had gone to sleep by itself afterwards. `caffeinate` keeps the Mac up, but only until the lid closes, and only if you remember to stop it later. The name is in the spirit of `caffeinate` and Amphetamine.

## Features

### Keep awake while agents work

- Keeps the Mac awake while any Claude Code session is busy, subagents and long tool calls included.
- Also Codex and OpenCode. Codex has hooks like Claude Code's, so the same setup covers the Codex CLI, the Codex app and T3 Code. OpenCode gets a small plugin. Claude Code inside the Claude desktop app or T3 Code uses Claude Code's own hooks.
- Other agents (Aider, Gemini CLI, Amp, Cursor Agent, Goose, Copilot CLI and more) count as working while they keep the processor busy. Their terminals no longer count as "a command is running".
- When an agent asks you something or wants permission and you haven't answered for 6 seconds, you get a notification and a ping. After 5 minutes (30 for a permission) it stops counting as work, so an unanswered question can't keep the Mac awake for hours.
- When the last session finishes, it waits until you've been idle for your display-sleep time, shows a 10 second warning you can cancel, and sleeps the Mac.
- "Stay awake" (menu bar menu or Settings) keeps the Mac awake for 30 minutes, 1 or 2 hours, or until you turn it off. "Custom..." takes any number of days, hours and minutes, up to 30 days. While a timer runs the menu has Add 30 minutes, Add 1 hour and Add time, and the menu bar counts down as `1:05:00`, or `2d 3h` once it's more than a day. When the timer runs out you get a notification.
- "While plugged in", in the same menu, keeps the Mac awake whenever it's on the charger, whether or not anything is working, and goes back to normal when you unplug it. The screen stays on too, so the Mac doesn't lock by itself, and with lid-closed mode set up you can shut the lid. Settings, Sleep has a switch for each of those. "I'm leaving" and a Mac that gets too hot still win.
- If a `caffeinate` you started by hand has been running for 10 minutes with nothing to end it, the menu says so and can stop it. One with a time limit, or one a coding agent started, is left alone.

### Lid closed

Optional. Close the lid and your agents keep going. A minute after they finish, the Mac sleeps.

- The screen locks as the lid closes, and other apps can be paused until you open it.
- It sleeps anyway if the battery runs low, the Mac gets too hot, or the lid has been shut longer than you allow.
- While the lid is shut it can also switch on Low Power Mode, mute the sound, turn the keyboard light off and pause Docker when nothing is running in it. See [With the lid shut](#with-the-lid-shut).
- With lid-closed mode set up, Stay awake can keep the lid shut too.
- Remote Control check-ins (optional, off by default): with the lid shut and the Mac asleep, macOS still wakes it for a few seconds every 10 to 20 minutes. Ephedrine turns those into a full wake for 2 minutes, so `claude remote-control` can pick up a message you sent from your phone. If Claude starts working, the Mac stays awake until it's done, then goes back to sleep. This only works on the charger: on battery, macOS never let one of those short wakes become a full wake, so Ephedrine doesn't try.

### I'm leaving

"I'm leaving" (in the menu bar menu) pauses other apps and turns the screen off while your agents work, then sleeps the Mac a minute after they're done. Move the mouse or open the lid and everything comes back. See [Pausing apps](#pausing-apps).

### Terminal and cmux helpers

Optional, for Terminal.app and cmux.

- Types `continue` when a session stops on an API error. If the network is down it waits for it to come back, then types it within seconds.
- Waits out a usage limit that resets within 6 hours and resumes after it. On battery it only stays awake for the last hour with the lid open, but if you close the lid while you're at the Mac it holds the wait until the reset. If the Mac falls asleep before that with the lid open, Ephedrine tries to wake it at its first nap after the reset (a sleeping Mac stirs every few minutes) and then types `continue`. With "I'm leaving" on it does the same, keeping your apps paused and the screen off. It doesn't try at the battery limit or with the lid shut, and the log says so when a wait is lost.
- Notices Claude working on screen when no hook fires.
- cmux needs one extra step, described in the [cmux](#cmux) section. If Ephedrine can't read the cmux password you saved (an update can lock it out), it tells you once.

### Your sessions

The menu lists the Claude Code, Codex and OpenCode sessions that are open: working, waiting for you or finished, with how long it's been. Click one to go to it: the right tab in Terminal and iTerm2, the pane in tmux, and in [cmux](#cmux) too once it's connected. For anything else the app itself comes to the front. A Claude Code background session goes to the window that's showing it, and when none is, you get the command that opens it. A session that needs you gets its own line at the top of the menu, and clicking its notification goes there too. There's also a shortcut for it ("Go to the agent that needs you, or finished last"), which has no key until you give it one.

Sessions show up here after their next prompt, once `ephedrine setup` has put the new hooks in.

### Usage meter

Your Claude session and weekly limits show in the menu, with an alert at a level you pick, once per limit until it resets. A mark on each bar shows how far through the 5 hours or 7 days you are ("Now: 4 hr 21 min of 5 hr", "Now: day 2 of 7"), so a bar past the mark means you're using it faster than it refills. When you are, the line under it says when you'd run out at that pace. While the menu is open the marks keep moving and the numbers refresh every minute.

If you use Codex, its limits show below Claude's with the same marks and the same alert. Ephedrine asks the Codex CLI for them (`codex app-server`), when you open the menu and every ten minutes while Codex works. Codex signs in by itself; Ephedrine doesn't see that sign-in. A switch in Settings turns it off.

The numbers can also sit next to the menu bar icon: the session, the week, or both (Settings, General, off to begin with). They turn orange, then red, as you get close.

"This week by session" in the menu shows which sessions used the most since your week began, and clicking one copies the command that reopens it. It adds up the transcripts Claude Code and Codex keep on this Mac, so it's each session's share of what you used here, not of your whole limit: claude.ai and other computers aren't in it. Neither company says how a limit weighs tokens. For Claude, Ephedrine weighs them by their API price, so take it as a good estimate.

### Battery and heat safety

- On battery, Ephedrine stops keeping the Mac awake for anything at 80, 50, 30, 20 or 10% (you pick, or only on the charger) until you plug in, so it never runs the battery flat.
- Background reasons (usage-limit waits with the lid open, the "also keep awake while" list) get an hour at most on battery.
- At that limit, once you're away (the lid shut, "I'm leaving", or the screen gone to sleep by itself while they work, after a 10-second heads-up; a video or a call keeps the screen on, so they never count), it pauses your agents and puts the Mac to sleep, since Claude Code keeps the Mac awake by itself. They pick up where they were when you plug in or come back. While you're at the Mac you only get a notification. You can turn this off in Settings.
- With the lid shut, it also reacts to low battery and heat. See [With the lid shut](#with-the-lid-shut).

### The menu

The menu opens with a card that says what's keeping the Mac awake and what happens next. Under that are small chips for the watts going in or out, the battery and the Wi-Fi name. The rows underneath show what the lid, Low Power Mode, the lid-shut extras, cmux, the hotspot and the network are doing right now, plus what you can do about it. Below those it lists what Ephedrine is holding (apps paused, Docker paused, sound muted, Low Power Mode on, the length of the last network gap), then anything that needs you, like another app having turned sleep off or a browser that would slow down. Orange marks anything that needs you. While you're on battery it also shows the battery limit.

The icon is a coffee cup with Claude's spark as the steam. In Settings you can have it match the menu bar, show an orange spark, or change color with the state.

### Keyboard shortcuts

Shortcuts work from any app. ⌃⌥⌘E opens the menu and ⌃⌥⌘L is "I'm leaving" (press it again for "I'm back"). You can also give a shortcut to Stay awake (until you turn it off, or off again), to turning keep-awake for agents on or off, to going to the agent that needs you, and to Settings. Change or clear any of them in Settings, Shortcuts. A shortcut needs two of ⌃ ⌥ ⌘ (or an F key on its own) so it never takes a key other apps use, and if another app already has one, Settings says so. No extra permission is needed.

### Sounds

Ephedrine can play a sound when something happens, so you don't have to watch the screen. By default you hear one when a Claude session finishes its turn and is waiting for you, when the Mac is about to sleep, when the battery reaches your limit, when your usage passes the alert level (and when a session hits its limit, if you've turned on continuing after a usage limit), when an agent has been waiting for your answer for 6 seconds, and when something needs you (auto-continue gave up, the Mac got too hot, lid-closed mode stopped, or the cmux password needs saving again). There's also a separate sound for when the last working session finishes, which starts set to None.

A finished session only makes a sound if its turn took 10 seconds or more, so quick answers you're already looking at stay quiet. Finishing means Claude ended its turn. A permission prompt or a question in the middle of a turn has its own sound.

Pick the sound for each one in Settings, Sounds, or set it to None. The list has the sounds that come with macOS plus any you put in the Sounds folder in your Library. Sounds play at your Mac's volume. They stay quiet with the lid shut and while "I'm leaving" is on. They don't follow Focus or Do Not Disturb, so set quiet hours in the same pane for the hours you're asleep, or turn them off with the switch at the top.

## Install

```sh
brew install 3xyy/tap/ephedrine
ephedrine setup
```

`ephedrine setup` puts the app in `~/Applications`, adds its hooks to `~/.claude/settings.json` (your version without them is kept as `settings.json.ephedrine-bak`), adds Codex's hooks and OpenCode's plugin if you have them, and starts it. The first launch opens a setup screen that goes through each permission. Claude Code sessions that were already open need a restart to pick up the hooks.

The formula builds from source, so you need macOS 14.4 or later and the Xcode Command Line Tools, which Homebrew already requires.

To update, run `brew upgrade ephedrine`, then `ephedrine setup` again to swap in the new build.

`ephedrine status` shows what's installed, `ephedrine agents` adds only the hooks (handy after installing Codex or OpenCode later), `ephedrine logs` follows the log, and `ephedrine uninstall` removes it.

## Quick start

1. Run the two install commands above.
2. Go through the setup screen and click only the permissions you want. Nothing is requested until you click its button.
3. Restart any Claude Code (or Codex, or OpenCode) session that was already open, then start a task. The menu card says what is keeping the Mac awake.

Lid-closed mode and the Terminal helpers are optional and live in Settings. The usage meter needs Keychain access to Claude Code's sign-in, and everything else works without it.

## Using it

Open the menu from the menu bar icon or with ⌃⌥⌘E. Open Settings with ⌘, from the menu.

| Pane | What's there |
|---|---|
| Now | What's keeping the Mac awake and what happens next, "I'm leaving", Stay awake, and clearing a stuck "working" state after Ctrl-C |
| General | The on/off switch, extra things to stay awake for (a running Terminal command, `top` or `tail -f`, SSH, downloads, Claude busy in Terminal), Open at login, the App Nap switch, and the menu bar icon: its colors (match the menu bar, an orange spark, or colored by state) and whether your usage limits show beside it |
| Sleep | What happens when your agents finish (sleep once you're away, always sleep, or nothing), how long to wait, battery or adapter only, staying awake while plugged in, the battery limit for everything (down to 80, 50, 30, 20 or 10%, or only on the charger), and the level where Low Power Mode comes on |
| Lid closed | Lid-closed mode, Remote Control check-ins, the screen lock, pausing apps, mute, keyboard light, Docker, Low Power Mode, the browser warning, the iPhone hotspot, and when to sleep anyway: heat, and how long the lid can stay shut |
| Agents | Retry after API errors, continue after a usage limit resets, continue after a network outage (tmux), cmux, usage alerts |
| Away | Apps "I'm leaving" never pauses, and apps it always pauses. Terminals, code editors, browsers, Xcode, Simulator, call apps and password managers are already on the first list |
| Shortcuts | The keyboard shortcuts: record a new one, clear one, or reset them all |
| Sounds | The on/off switch for sounds, and which sound plays for what |

About has the permissions, the update check and the log. If something goes wrong, "Copy details" there copies your versions, power, lid and settings for a bug report, without the names of your apps, folders or networks.

The heat setting uses macOS's thermal pressure level (Warm, Hot, Very hot) because apps can't read a temperature in degrees. The pane shows the current level.

## How it works

### Knowing an agent is working

Claude Code runs a small hook script when you send a prompt, around every tool call, when a subagent starts and ends, and when it stops. The script keeps a marker file per session in `~/.claude/ephedrine/sessions` holding an expiry time, and the app checks every 3 seconds. A tool call or a subagent gets a two hour lease so a long build or agent can't time out halfway; the next hook shortens it again. A background agent stays counted after the main turn ends, until it finishes. Esc and Ctrl-C end a session's turn at once with Claude Code 2.1.335 or later; an older one fires no hook for them, so a cancelled prompt just expires (or press "Stop waiting" in Settings, Now).

A session waiting for you gets a `~wait` marker from Claude Code's notification hook, Codex's permission hook or OpenCode's events, and any later hook of that session clears it. Approving a command fires no hook until the command is done, so once you've typed in a terminal, an editor or an agent's own app, a permission no longer shows as waiting, and any touch of the Mac keeps the session counted as working: a build you just approved is never mistaken for one that wasn't.

Codex fires the same hooks with the same fields, plus one when you press Esc, so it runs the same script and its markers are named `codex-<session>`. `ephedrine agents` adds them to `~/.codex/hooks.json` (or `config.toml` if there's no `hooks.json`) together with the trust entries Codex wants, so you don't have to approve them in `/hooks`. Hooks of your own stay as they are, and if Codex can't load its config with the new ones in, both files are put back. The OpenCode plugin (`~/.config/opencode/plugins/ephedrine.js`) writes `opencode-<session>` markers from OpenCode's own events. For any other agent, Ephedrine adds up the processor time of the agent and everything it started, every 30 seconds, and counts it as working above 5% of one core. An idle agent uses about 2%.

The same hook notes where a session runs (its folder, process, terminal and app, and its tmux or cmux pane) in `~/.claude/ephedrine/places`, which is how the menu can take you there. The note goes when the session ends, and it never leaves the Mac.

### Power assertions

The app holds IOKit power assertions itself instead of running `caffeinate`. If it crashes, macOS drops the assertions and the Mac sleeps normally.

### Lid mode and the sudo rule

A MacBook sleeps when the lid closes regardless of power assertions. The one switch that stops it is `pmset disablesleep`, which needs root, so lid-closed setup asks for your password once and installs `/etc/sudoers.d/ephedrine`, checked with `visudo`, containing exactly:

```
you ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -b lowpowermode 0, /usr/bin/pmset -b lowpowermode 1
```

The last two let it turn Low Power Mode on for the battery while it keeps the Mac awake with the lid shut, on low battery or when the Mac runs hot. It only turns off a Low Power Mode it turned on itself. Setups from older versions keep working for the lid. To get Low Power Mode, run lid setup once more: the menu shows "Re-run lid setup to allow Low Power Mode" until you do, and the Lid closed pane has the same button. It asks for your password again and rewrites that one file.

### Crash safety

`disablesleep` and Low Power Mode are system-wide and outlive the app, so Ephedrine switches its own off when it quits, a watchdog process switches them off if the app crashes, and the next launch cleans up as well. Turning on Open at login makes sure that last step runs.

## Privacy and permissions

Nothing is requested until you click its button on the setup screen. You can reopen that screen from Settings → About.

| Permission | What it's for |
|---|---|
| Notifications | The warning before it sleeps the Mac. Without it the Mac still sleeps on schedule, just without the heads-up. |
| Control Terminal | The Terminal helpers read the text in your Terminal.app tabs to see Claude's status, and use `do script` to type `continue` into a tab that stalled. Going to a session from the menu uses it to pick the right tab. For iTerm2, macOS asks separately the first time you do that. |
| Keychain | The usage meter reads Claude Code's sign-in (`Claude Code-credentials`) and calls `api.anthropic.com/api/oauth/usage`, the same numbers `/usage` shows. That endpoint isn't documented, so it could change. The hotspot and cmux passwords you type into Ephedrine are saved here too, in items of Ephedrine's own. |
| Location | Only the hotspot feature, and only when you save a hotspot. macOS hides Wi-Fi names from apps until Location is allowed. Ephedrine never reads where you are. |
| Admin password, once | Only lid-closed mode. See [Lid mode and the sudo rule](#lid-mode-and-the-sudo-rule). |

Everything Ephedrine writes lives in `~/.claude/ephedrine`. That folder is readable only by you, and so are the files in it (the log names networks and processes). Ephedrine tightens them at every launch and never loosens one.

Session names and "This week by session" come from the transcripts in `~/.claude/projects` and `~/.codex/sessions`. Ephedrine reads those on your Mac when you open the menu, and nothing from them is sent anywhere.

Besides the usage meter, the only network request is an update check: every 6 hours Ephedrine reads the Homebrew formula (`raw.githubusercontent.com/3xyy/homebrew-tap/main/Formula/ephedrine.rb`) and shows "Update available" at the top of the menu when it installs a newer version. Turn it off in Settings → About.

The app is ad-hoc signed because I don't have an Apple Developer ID. macOS ties Terminal control and the keychain's Always Allow to the exact build, so after an upgrade it asks for those two again.

The same goes for a cmux or hotspot password you saved: after an upgrade Ephedrine can't read it until you type it again, and until then it isn't watching cmux. If you'd rather not retype it, turn on "Keep saved passwords across updates" in Settings, Agents. Ephedrine then keeps a second copy in your keychain that macOS's own `security` tool can read, which no upgrade changes. The trade-off is that any program running as you can read that copy the same way without being asked, so it's off unless you turn it on. Turning it off removes the copies.

One private API is involved: `SACLockScreenImmediate` (login.framework) locks the screen when the lid closes. If a macOS update removes it, that feature logs an error and everything else carries on. (DisplayServices is only used to put the brightness back if an older version was interrupted while it had dimmed the screen.)

## Control it from other apps

There's a [Raycast extension](https://www.raycast.com/3xy/ephedrine) with the status, your usage limits, Stay awake and "I'm leaving".

Ephedrine answers `ephedrine://` links, so Raycast, Shortcuts, a script or `open` in Terminal can drive it:

| Link | Does |
|---|---|
| `ephedrine://stay-awake` | Stay awake until you turn it off |
| `ephedrine://stay-awake?minutes=90` | Stay awake for 90 minutes (1 to 43200) |
| `ephedrine://stay-awake/add?minutes=30` | Add 30 minutes, or start a timer if none is running |
| `ephedrine://stay-awake/off` | Turn Stay awake off |
| `ephedrine://away/on`, `/off`, `/toggle` | I'm leaving, I'm back |
| `ephedrine://keep-awake/on`, `/off`, `/toggle` | The main "keep awake while agents work" switch |
| `ephedrine://settings` | Open Settings |

For example `open "ephedrine://stay-awake?minutes=60"`. Anything else is refused and logged. A browser asks before it opens one of these, and none of them can change a setting other than the main switch or run anything. When a link turns the main switch off you get a notification with a button to turn it back on.

While it runs, Ephedrine keeps `~/.claude/ephedrine/status.json` (readable only by you) up to date: the menu's headline, whether it's keeping the Mac awake, the Stay awake timer, away mode, which agents are working, which wait for you and in which folder, and your usage limits as the menu shows them. It's removed on quit; check `pid` too, in case Ephedrine didn't get to quit cleanly.

## Advanced features

<a id="pausing-apps"></a>
<details>
<summary>Pausing apps</summary>

"I'm leaving" and the lid pause stop every regular app except the ones on the keep-running list. Pausing an app also pauses the helper processes it started (Electron apps have several), and they all come back together. The Away pane has an "Always pause" list for apps that should stop even if they'd normally be kept running. Any app that is hosting Claude Code, such as a terminal or an editor, is never paused. Docker Desktop is never paused by this rule either, only by the Docker option under [With the lid shut](#with-the-lid-shut).

</details>

<a id="with-the-lid-shut"></a>
<details>
<summary>With the lid shut (Low Power Mode, sound, keyboard light, Docker, browsers)</summary>

These happen while lid-closed mode keeps the Mac awake with the lid shut and no external display, whether for an agent, for Stay awake or because it's plugged in, and are undone when you open the lid or Ephedrine quits. A Remote Control check-in counts too: for its 2-minute window apps are paused and the sound is muted, if you have those on, and Low Power Mode and the Docker pause only start if the check-in turns into work. If the app crashes, a watchdog undoes what a shell can, and the next launch finishes the rest.

- Low Power Mode comes on to save battery. It also comes on when the battery drops below the level you pick (50, 40 or 30%, or never), and when the Mac gets hot. Once the heat or low battery has passed, it stays on for up to 5 more minutes while Ephedrine is still keeping the Mac awake, so it doesn't flip on and off. While you're on battery under that level it leaves Low Power Mode on, even after it stops keeping the Mac awake or quits, and turns it off once you plug in. It only turns off a Low Power Mode Ephedrine turned on, never one you set yourself. At critical heat Ephedrine stops keeping the Mac awake at all and says so in a notification, until it cools down. This needs the lid setup re-run once, as described under [Lid mode and the sudo rule](#lid-mode-and-the-sudo-rule).
- The sound is muted and comes back when you open the lid. If you unmuted it yourself in between, it's left alone.
- The keyboard light goes off. That uses a private macOS interface, so on a macOS version where it doesn't match, Ephedrine skips it and Settings says so.
- Docker Desktop is paused, if you turn that on (it's off by default), but only when no container is running. Ephedrine asks Docker twice, and if it doesn't answer, Docker keeps running.
- If Chrome, Edge, Brave, Arc, Comet or Chromium is running without the two flags that stop it slowing down hidden windows, the menu says the browser is throttled with the lid shut. "Relaunch Chrome unthrottled" asks first, quits it, and starts it again with the flags and the same profile.

</details>

<details>
<summary>Network outages and tmux nudges</summary>

Ephedrine notices when the network drops and shows the length of the last gap in the menu. After an outage of 90 seconds or more, it can type `continue` into tmux panes you chose, in the Agents pane in Settings. A pane only gets typed into after you mark it by running this in tmux:

```sh
tmux set-option -p -t <pane> @ephedrine-nudge on
```

Settings shows the command with your pane filled in. Panes that are dead, in copy mode or have input off are skipped. Pressing Enter after `continue` is a separate switch and starts off.

</details>

<a id="cmux"></a>
<details>
<summary>cmux</summary>

cmux is on the keep-running list, so it keeps going while you're away. For the Terminal helpers to work there too (typing `continue`, waiting out a usage limit, noticing Claude is busy), set cmux's Automation setting to Password mode, then type that password in Settings, Agents, cmux. Ephedrine keeps it in your keychain and hands it to cmux's command line through an environment variable. Until then Settings says "Not connected" and only Terminal.app is used. It only types into an empty Claude Code prompt or its limit menu, the same as in Terminal.

</details>

<details>
<summary>iPhone hotspot</summary>

If you put your phone's hotspot name and password in the Lid closed pane, Ephedrine joins it when Wi-Fi drops while it is keeping the Mac awake, so a long task doesn't stall on a lost connection. It tries after 5 seconds, then 10, 20 and 30, then every 30. It doesn't try when Wi-Fi is switched off or Ethernet is working. The password goes in your login keychain. If it can't be read, which can happen after reinstalling, Ephedrine skips the join and the menu asks you to enter it again. macOS needs Location allowed before it shows apps any Wi-Fi names, so Ephedrine asks the first time you save. On the iPhone side, set System Settings, Wi-Fi, Ask to join hotspots to Automatically.

</details>

<details>
<summary>App Nap</summary>

macOS slows down apps it thinks you aren't looking at. If you turn on "Never let App Nap slow down terminals, editors and agents" in General, Ephedrine sets `NSAppSleepDisabled` for those apps. It writes down each app's old value first and puts it back when you turn the switch off or run `ephedrine uninstall`. Each app notices the next time it opens. It's off by default.

</details>

## FAQ

### The icon still looks old after an upgrade

If the old icon still shows after an upgrade, macOS is showing a cached copy. Run `killall Dock`.

### macOS asked for permissions again after an upgrade

The app is ad-hoc signed, and macOS ties Terminal control and the keychain's Always Allow to the exact build, so it asks for those two again. See [Privacy and permissions](#privacy-and-permissions).

### Where is the log?

`~/.claude/ephedrine/ephedrine.log`, or run `ephedrine logs` to follow it.

### How do I see what's installed?

Run `ephedrine status`.

## Limits

- The Terminal helpers work with Terminal.app and, once connected, cmux. They only see what's on screen. In iTerm, Ghostty or VS Code the hooks still keep the Mac awake, but nothing gets typed.
- Typing "continue" after an error and usage-limit resume are for Claude Code only. Codex and OpenCode retry on their own.
- An agent without hooks is judged by processor use, so one waiting a long time on a slow model with nothing on screen moving can look idle.
- Usage-limit resume answers Claude Code's menu by option label. If the wording changes it leaves the menu alone and says so in the log.
- Weekly limits are never waited out, so the Mac isn't held awake for days.

## Uninstall

```sh
ephedrine uninstall
brew uninstall ephedrine
```

If you set up lid-closed mode, `ephedrine uninstall` prints the `sudo rm` command for its sudo rule.

## Building from source

```sh
git clone https://github.com/3xyy/ephedrine && cd ephedrine
scripts/ephedrine setup   # builds, installs to ~/Applications, adds the hooks
scripts/build.sh          # rebuild and relaunch after a change
swift test                # needs full Xcode for the Testing framework
```

The decision logic (hook markers, terminal text parsing, lid-closed rules, usage parsing, settings) lives in `Sources/EphedrineCore` and has unit tests. `Sources/Ephedrine` is the app around it.

To stop macOS re-asking for permissions after every rebuild, create a self-signed code-signing certificate called "Ephedrine Dev" in Keychain Access (Certificate Assistant → Create a Certificate). The build scripts use it automatically, or set `CODESIGN_IDENTITY` to another one. `scripts/build.sh` also refreshes LaunchServices on every build, so Finder and the Dock pick up a changed icon.

To try the lid features with the lid open, build the simulation variant with `LID_SIMULATION=1 scripts/build.sh`. It reads `~/.claude/ephedrine/simulate-lid` instead of the lid sensor, and the file says `closed` or `open`. With no file it uses the real lid. The menu shows "Lid simulation build" so you can't mistake it for the normal app. The normal build never reads that file.

## Credits and license

Many of the lid-shut features started as ideas from Insomnia by Krish Garg (github.com/krishhgg/Insomnia), MIT licensed.

MIT. Not affiliated with Anthropic; Claude and Claude Code are trademarks of Anthropic.
