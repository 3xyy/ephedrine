#!/bin/sh
# Ephedrine hook. Claude Code (and Codex, which has the same hooks and the
# same event fields) calls this to signal busy/idle per session.
#   hook.sh busy <lease_seconds> [agent]  -> mark busy until now+lease
#   hook.sh idle [agent]                  -> mark session finished (remove its markers)
#   hook.sh wait [agent]                  -> the session is waiting for its human
# [agent] names another agent ("codex"): its markers are "<agent>-<sid>", so
# the app can tell whose sessions are working. Claude Code's have no prefix.
#
# Each marker file holds an expiry epoch (now + lease). The Ephedrine menu-bar
# app treats the session as busy while any of its markers is live. A SHORT
# lease covers Claude just generating; a LONG lease covers a running tool.
# (Claude Code before 2.1.335 fires no hook on Esc or Ctrl-C, so there the
# lease is the recovery mechanism.) Core SessionMarkers.swift reads them.
#
#   <sid>            the session (UserPromptSubmit / PostToolUse, short lease)
#   <sid>~<tool>     one running tool call (PreToolUse, long lease), removed by
#                    that call's PostToolUse or PostToolUseFailure
#   <sid>~ask-<tool> the same for a call that only asks the human something
#   <sid>~sub-<id>.<tool> the same for subagent <id>'s tool call
#   <sid>~agent-<id> one running subagent (SubagentStart), removed by its
#                    SubagentStop. Its own lease, renewed by each of the agent's
#                    hooks: Esc fires no SubagentStop, so it must run out by itself.
#   <sid>~bg-<id>    a command still running in the background when the turn ended:
#                    when it was first seen, not an expiry. The app applies the
#                    limit you set, so a server doesn't get a fresh one each turn.
#   <sid>~wait       "<since> question|permission|limit <folder>": it asked
#                    something and has no answer. Any later hook of the session
#                    clears it. Approving a tool fires no hook until the tool is
#                    done, so the app doesn't trust "permission" for long.
#   <sid>~stopped    the turn was interrupted (Esc) at this time: it's over but
#                    not "finished". The app reads it and removes it.
#
# Per-call markers matter for subagents: their tool calls carry the parent's
# session_id, so with one marker per session a subagent's PostToolUse cut the
# parent Agent call's 2-hour lease to 5 minutes, and a subagent that then
# generated for 5+ minutes looked "finished" (2026-10-05: the Mac slept mid-task).
# Stop (the main turn ended) removes the session's markers but not its agents':
# a *background* agent keeps working after the main turn ends, and on
# 2026-10-20 one still generating looked finished, so the Mac slept with the lid
# shut. Claude Code's Interrupt is the same: it ends the main turn only.
# SessionEnd removes them all, and so does Codex's Interrupt.

dir="$HOME/.claude/ephedrine/sessions"
mkdir -p "$dir"

action="$1"
case "$action" in
    busy) lease="${2:-300}"; agent="${3:-}" ;;
    *)    lease=300; agent="${2:-}" ;;
esac
agent=$(printf '%s' "$agent" | tr -cd 'a-z')
input=$(cat)

# Top-level JSON fields via plutil (a sed match could hit the same key inside
# tool_input / tool_response). Empty if absent: macOS 15's plutil prints
# "Could not extract value" on stdout, so its output counts only when it
# succeeded (CI 2026-10-22: that text became an agent id).
plutil="${EPHEDRINE_PLUTIL:-/usr/bin/plutil}"   # tests stand in a plutil that behaves like macOS 15's
field() {
    out=$(printf '%s' "$input" | "$plutil" -extract "$1" raw -o - - 2>/dev/null) || return 0
    printf '%s' "$out"
}
clean() { tr -cd 'A-Za-z0-9._-'; }

sid=$(field session_id | clean)
event=$(field hook_event_name)
tid=$(field tool_use_id | clean)
aid=$(field agent_id | clean)
tool=""
odd=""
if [ -z "$sid" ]; then
    odd=1
    # plutil refuses the whole thing over one odd value (a \u0000 or half an
    # emoji in a tool's output). These fields come before the tool's input,
    # and its id after the output, where the last one there is counts.
    head=${input%%\"tool_input\"*}
    pick() { printf '%s' "$1" | LC_ALL=C tr -d '\n' | LC_ALL=C sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"; }
    sid=$(pick "$head" session_id | clean)
    event=$(pick "$head" hook_event_name)
    aid=$(pick "$head" agent_id | clean)
    tid=$(pick "$input" tool_use_id | clean)
    tool=$(pick "$head" tool_name)
elif [ "$event" = "PreToolUse" ] || [ -n "$aid" ]; then
    tool=$(field tool_name)
fi
[ -z "$sid" ] && sid="default"
[ -n "$agent" ] && sid="$agent-$sid"
agent_lease=1800
now=$(date +%s)
# This session's markers. ":?" stops the script rather than let an empty name
# reach a removal below.
mark="${dir:?}/${sid:?}"

# Where the session runs, for the menu's Sessions and "go to it": one fact per
# line in places/<sid>. Written at each prompt, since a resumed session may be
# in another window. The file's date is when the turn began, or ended (touched
# under idle). SessionEnd removes it, and the app those whose process is gone.
place="$HOME/.claude/ephedrine/places/${sid:?}"
say() { case "$2" in ''|*[[:cntrl:]]*) ;; *) printf '%s=%s\n' "$1" "$2" ;; esac; }
note_place() {
    [ "$sid" = "${agent:+$agent-}default" ] && return 0
    [ "$event" = "UserPromptSubmit" ] || [ ! -e "$place" ] || return 0
    folder=$(field cwd | tr -d '[:cntrl:]')
    # The agent is the first one up that isn't a shell between it and this script.
    pid=$PPID; tty=""; tries=0
    while [ "$tries" -lt 6 ] && [ "${pid:-0}" -gt 1 ]; do
        set -f
        # shellcheck disable=SC2046
        set -- $(ps -o ppid=,tty=,comm= -p "$pid" 2>/dev/null)
        set +f
        [ $# -ge 3 ] || return 0
        up=$1; tty=$2; shift 2; name="$*"
        case "${name##*/}" in sh|bash|zsh|dash|ksh|fish|env|-*) pid=$up ;; *) break ;; esac
        tries=$(( tries + 1 ))
    done
    case "$tty" in tty*) tty="/dev/$tty" ;; *) tty="" ;; esac
    (
        umask 077
        mkdir -p "${place%/*}"
        {
            say cwd "$folder"; say pid "$pid"
            # A background session has no window, and its environment is an old one's.
            # (Claude keeps CLAUDE_CODE_SESSION_KIND=bg from its hooks, but passes this on.)
            if [ -n "${CLAUDE_JOB_DIR:-}" ]; then say job "${CLAUDE_JOB_DIR##*/}"; else
                say tty "$tty"; say app "${__CFBundleIdentifier:-}"
                say tmux "${TMUX_PANE:-}"; [ -n "${TMUX_PANE:-}" ] && say tmux_socket "${TMUX%%,*}"
                say cmux "${CMUX_SURFACE_ID:-}"
            fi
        } > "${place%/*}/.$sid.$$"
        mv -f "${place%/*}/.$sid.$$" "$place"
    ) 2>/dev/null
}

# The commands Claude Code still runs in the background as its turn ends (Stop's
# background_tasks, seen with 2.1.358). When one is done, Claude Code starts a
# turn by itself, and that turn's Stop no longer lists it. Fails when the list
# isn't there: an older Claude Code, or it couldn't tell.
background_ids() {
    if [ -n "$odd" ]; then   # inside a text every quote has a backslash, so this only finds the list itself
        case "$input" in *'"background_tasks":['*) ;; *) return 1 ;; esac
        printf '%s' "${input#*\"background_tasks\":[}" | LC_ALL=C grep -oE '[{]"id":"[A-Za-z0-9._-]+","type":"(shell|monitor)"' | cut -d'"' -f4
        return 0
    fi
    many=$(field background_tasks)   # of a list, that's how long it is
    case "$many" in ''|*[!0-9]*) return 1 ;; esac
    i=0
    while [ "$i" -lt "$many" ]; do
        case "$(field "background_tasks.$i.type")" in shell|monitor) field "background_tasks.$i.id" | clean; echo ;; esac
        i=$(( i + 1 ))
    done
}
note_background() {
    running=$(background_ids) || return 0
    for b in $running; do [ -e "$mark~bg-$b" ] || echo "$now" > "$mark~bg-$b"; done
    for f in "$mark~bg-"*; do
        [ -e "$f" ] || continue
        printf '%s\n' "$running" | grep -qxF -- "${f##*~bg-}" || rm -f "${f:?}"
    done
}

# At the level of a usage limit you set, Ephedrine leaves pause/<agent>: when it
# runs out (renewed while the app runs), which pause it is, and what to say.
# True when this event is where the session stops; the answer is on stdout.
# Claude Code ends the turn after the call that just ran. A subagent's answer
# ends only the subagent, so every event of a stopped session gets one. Codex
# can't be stopped from a hook, so its next call is refused with the reason.
# stopped/<sid> says who was stopped, for the app to continue. Your next message
# there goes on: anyway/<sid> keeps that for the rest of this pause.
pause="$HOME/.claude/ephedrine/pause"
paused() {
    case "$event" in
        UserPromptSubmit)
            [ -e "$pause/stopped/${sid:?}" ] || return 1
            # A background agent or command that's done starts a turn by itself: that
            # isn't you (2.1.358 hands an agent's report over as an <agent-message>).
            case "$(field prompt)" in *"<task-notification>"*|*"<agent-message "*) return 1 ;; esac
            mkdir -p "$pause/anyway" && mv -f "$pause/stopped/${sid:?}" "$pause/anyway/${sid:?}"
            return 1 ;;
        PostToolUse|PostToolUseFailure) [ -z "$agent" ] || return 1 ;;
        PreToolUse) [ "$agent" = "codex" ] || return 1 ;;
        *) return 1 ;;
    esac
    [ -f "$pause/${agent:-claude}" ] || return 1
    until=""; id=""; why=""
    { read -r until; read -r id; read -r why; } < "$pause/${agent:-claude}"
    case "$until" in ''|*[!0-9]*) return 1 ;; esac
    [ "$now" -lt "$until" ] || return 1
    [ "$(cat "$pause/anyway/${sid:?}" 2>/dev/null)" = "$id" ] && return 1
    mkdir -p "$pause/stopped" && printf '%s\n' "$id" > "$pause/stopped/${sid:?}"
    why=$(printf '%s' "${why:-Paused by Ephedrine}" | LC_ALL=C tr -cd ' -~' | tr -d '"\\')
    if [ -n "$agent" ]; then
        printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$why"
    else
        printf '{"continue":false,"stopReason":"%s"}\n' "$why"
    fi
}
if [ "$action" = "busy" ] && paused; then
    [ -n "$agent" ] && exit 0   # refused, so no call to mark; its Stop ends the turn
    # Neither the turn nor the subagent gets a Stop of its own after this.
    if [ -n "$aid" ]; then event=SubagentStop; else action=idle; event=Interrupt; fi
fi

case "$action" in
    busy)
        # A subagent hands its report over with a tool call, and that call's
        # PostToolUse comes just after its SubagentStop (2026-12-21: 60 ms), so
        # it put the marker back and a finished agent held the Mac for 30 minutes.
        # For an agent that looks up web pages it's the only sign of its end: no
        # SubagentStop comes (2.1.358, 2026-12-24), and its mark stayed for 30 minutes.
        if [ "$tool" = "SubagentHandback" ]; then
            [ "$event" = "PostToolUse" ] && [ -n "$aid" ] && rm -f "${mark:?}~agent-$aid" "${mark:?}~sub-$aid."*
            exit 0
        fi
        # Claude Code's own helper ends about 0.5 s after Stop, with no type and no
        # SubagentStart (2.1.358, 2026-12-24). It isn't work: it made every finished
        # chat count as working for 5 more minutes.
        [ "$event" = "SubagentStop" ] && [ -n "$aid" ] && [ ! -e "$mark~agent-$aid" ] && [ -z "$(field agent_type)" ] && exit 0
        expiry=$(( now + lease ))
        case "$event" in
            PostToolUse|PostToolUseFailure)
                [ -n "$tid" ] && rm -f "${mark:?}~$tid" "${mark:?}~ask-$tid" "${mark:?}~sub-$aid.$tid"
                # A call the interrupt cut short, reported late: the turn stays over.
                [ -z "$aid" ] && [ -e "$mark~stopped" ] && exit 0 ;;
        esac
        note_place
        [ -z "$aid" ] && rm -f "${mark:?}~stopped"
        # Work goes on, so the wait is over. A subagent at work says nothing
        # about a question the main turn asked; it may about a permission.
        if [ -z "$aid" ] || grep -q ' permission' "$mark~wait" 2>/dev/null; then rm -f "${mark:?}~wait"; fi
        # Anything a subagent does renews its marker (SubagentStop removes it below).
        if [ -n "$aid" ] && [ "$event" != "SubagentStop" ]; then
            echo $(( now + agent_lease )) > "$mark~agent-$aid"
        fi
        if [ "$event" = "PreToolUse" ] && [ -n "$tid" ]; then
            kind=""
            [ -n "$aid" ] && kind="sub-$aid."
            case "$tool" in AskUserQuestion|ExitPlanMode) kind="ask-" ;; esac
            echo "$expiry" > "$mark~$kind$tid"
        elif [ "$event" = "SubagentStart" ] && [ -n "$aid" ]; then
            :   # written above
        else
            if [ "$event" = "SubagentStop" ] && [ -n "$aid" ]; then
                rm -f "${mark:?}~agent-$aid" "${mark:?}~sub-$aid."*
            fi
            echo "$expiry" > "$mark"
        fi
        ;;
    idle)
        if [ "$event" = "SessionEnd" ]; then rm -f "${place:?}" "$pause/stopped/${sid:?}" "$pause/anyway/${sid:?}"; elif [ -e "$place" ]; then touch "$place"; fi
        keep_agents=""
        [ "$event" = "Stop" ] && keep_agents=1
        if [ "$event" = "Interrupt" ]; then
            echo "$now" > "$mark~stopped"   # before the markers go, so the app never sees just "gone"
            [ -z "$agent" ] && keep_agents=1
        fi
        [ "$event" = "Stop" ] && note_background
        rm -f "${mark:?}"
        for f in "$mark~"*; do
            case "$f" in
                *"~bg-"*) [ "$event" = "SessionEnd" ] || continue ;;   # Esc leaves them running
                *"~stopped") [ "$event" = "Interrupt" ] && continue ;;
                *"~agent-"*) [ -n "$keep_agents" ] && continue ;;
                # A background agent's long build outlives the main turn. After Esc
                # it can't be told from one that was cut short, so not then.
                *"~sub-"*) [ "$event" = "Stop" ] && continue ;;
            esac
            rm -f "${f:?}"
        done
        ;;
    wait)
        since=$now
        kind=permission
        case "$event" in
            Notification)
                case "$(field notification_type)" in
                    permission_prompt)
                        # The same notice for a question and a permission: the open call tells them apart.
                        for f in "$mark~ask-"*; do [ -e "$f" ] && kind=question; done ;;
                    elicitation_dialog|elicitation_url_dialog) ;;
                    quota_auto_resume_stale) kind=limit ;;
                    *) exit 0 ;;
                esac ;;
            # Codex says so at once, Claude Code after 6 s without a key: give both the same time to be answered.
            PermissionRequest) since=$(( now + 6 )) ;;
        esac
        folder=$(field cwd | tr -d '[:cntrl:]')
        folder=$(basename "${folder:-/}" | LC_ALL=en_US.UTF-8 cut -c1-60)   # without it, a long name could be cut inside a letter
        [ "$folder" = "/" ] && folder=""
        printf '%s %s %s\n' "$since" "$kind" "$folder" > "$mark~wait"
        ;;
esac

exit 0
