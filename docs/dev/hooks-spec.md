# Isla agent hooks: implementation spec

Status: research spec, written 2026-12-04, for the hook-based integrations on branch `feat/v3-cockpit`.

Versions checked:

| Agent | Version | How it was checked |
|---|---|---|
| Claude Code | 2.1.335 | Installed here |
| Codex CLI | 0.173.0 | Installed here; `codex features list` reports `hooks  stable  true` |
| Cursor, now Grok Build | Docs only | Not installed |
| Gemini CLI | `main` branch | Not installed |
| OpenCode | `dev` branch | Not installed |

Nothing in `~/.claude`, `~/.codex` or elsewhere was changed while this was written, and no agent sessions were started.

Every claim carries one of these tags:

- **[V]**: confirmed in official docs or in the agent's own source code. The URL is given inline.
- **[C]**: what a competitor's code does. That is evidence of real behaviour, not a guarantee:
  - **CodeIsland**: <https://github.com/wxtsky/CodeIsland>, MIT.
  - **OVI**: Open Vibe Island, <https://github.com/Octane0411/open-vibe-island>, GPL. Read for understanding only; none of its code was copied.
- **[U]**: unverified or inferred. Test it before shipping. The test is in §10.

The existing Isla code already has most of the plumbing:

- `IslaCore/Hooks/HookProtocol.swift`: newline-delimited `HookEnvelope` and `HookReply`; the socket is `~/Library/Application Support/Isla/run/isla.sock`.
- `HookConfigMerge.swift`
- `HookReplies.swift`
- `ProcessLineage.swift`

This spec calls the helper `isla-hook`. In the current code it is `isla-cli hook <agent> <event>`. Either name works, but the command string must stay byte-for-byte stable across app updates (see §3.1 on the Codex trust hash).

---

## 0. TL;DR decisions

1. **Claude Code approvals.** Use **`PermissionRequest`**, blocking, with `timeout: 86400`. **`PreToolUse`** is observe-only: the helper prints nothing and exits 0. The same `PermissionRequest` hook answers **AskUserQuestion** and **ExitPlanMode**: send `behavior:"allow"` plus `updatedInput`.
2. **Codex approvals.** Use **`PermissionRequest`** in `~/.codex/hooks.json`. It supports allow and deny only. "Always allow" has to be written as a `~/.codex/rules/*.rules` `prefix_rule`, which takes effect next session, and Isla also remembers it for the current session. Codex **`request_user_input` can't be answered through hooks.** The only route is app-server JSON-RPC `item/tool/requestUserInput`, and only for threads Isla's app-server connection can see.
3. **Codex trust.** Every new or changed hook must be trusted by the person in Codex `/hooks`, because trust is stored per definition hash. So **never change the command string after the first install.**
4. **Cursor is now "Grok Build"** (renamed 2026-11-30). Make it **observe-only** in v1, and drop the Claude-format events that Grok Build replays from `~/.claude/settings.json`.
5. **Gemini CLI.** A `BeforeTool` `"allow"` does **not** skip Gemini's own confirmation (source, §5.4). Make it **observe-only**: Isla shows "needs you" from `Notification` (`ToolPermission`) and jumps to the terminal.
6. **OpenCode.** Use a JS plugin dropped in `~/.config/opencode/plugins/isla.js`, which OpenCode 2 auto-discovers, so no config edit is needed. Answer with `ctx.permission.reply({sessionID, requestID, decision})`, and dismiss the card on `permission.replied`.
7. **Fail-open everywhere.** If anything fails (no socket, timeout, bad reply), print nothing and exit 0. **Never exit 2**: on Claude, Codex and Gemini, exit 2 *blocks* or *continues* the agent.

---

## 1. Helper contract (`isla-hook`), common to all agents

### 1.1 Invocation

- **Agents with shell-command hooks:** `isla-hook hook <agent> <Event>`. The current code uses `isla-cli hook <agent> <event>`.
  - Pass the event name on the command line, because Cursor, Gemini and some Codex payloads don't name it reliably.
  - Pass `--blocking` only on the events where Isla answers.
- **Claude only:** use **exec form** (`"command": "<abs path>", "args": [...]`) so no shell runs and no profile output can pollute stdout [V] <https://code.claude.com/docs/en/hooks#exec-form-and-shell-form>.
- **Codex** always runs the string through `$SHELL -lc "<command>"` in a new session [V] (`codex-rs/hooks/src/engine/command_runner.rs`, `build_command`).
  - A **login** zsh sources `~/.zprofile` and `~/.zlogin`. Anything those files print to stdout lands before Isla's JSON and corrupts the decision [V]: Codex parses stdout. Plain text on `Stop` and `SubagentStop` is "invalid for this event" <https://learn.chatgpt.com/docs/hooks>.
  - The installer should warn if `zsh -lc true` prints anything.

### 1.2 Stdin, then envelope

1. Read stdin to EOF, with a 5 s guard.
2. Parse it as a JSON object. If it isn't one, exit 0 silently.
3. Build `HookEnvelope{v, id, agent, event, blocking, payload, context}`. These shapes already exist in `HookProtocol.swift`.
4. Fill `context`:
   - `parentPID`
   - `ancestors`: up to 12 entries, from `ProcessLineage.chain`.
   - `cwd`
   - the whitelisted env vars (§8).
   - The helper should also add **`tty`**. Resolve it by walking `ancestors` and reading each process's controlling terminal, either with `proc_pidinfo(PROC_PIDTBSDINFO)` → `e_tdev`, or with `ps -o tty= -p <pid>`.

   `/dev/tty` **can't be opened from a hook**:
   - Claude: "command hooks run in their own session without a controlling terminal" [V] <https://code.claude.com/docs/en/hooks#hook-input-and-output>.
   - Codex: `ProcessMode::NewSession` [V] (`command_runner.rs`).

### 1.3 Socket and timeouts

These are recommendations. The CodeIsland and OVI numbers are noted where they differ.

| Phase | Non-blocking event | Blocking event |
|---|---|---|
| Socket ownership check | `lstat` must show the socket is owned by the current uid; after connect, check `getpeereid`. CodeIsland does both [C]. | Same |
| Connect | 300–1000 ms. CodeIsland uses 1000 ms [C]. | 3000 ms [C] |
| Send | Write one line, then close. Isla's server reads to `\n`, so a half-close is fine. | Write one line, then wait for the reply line |
| Wait for reply | None | Until the agent kills the hook. The agent's `timeout` is the real cap. |
| Overall guard | `alarm(4)` | Only around connect and send. Clear the alarm (`alarm(0)`) before waiting. |

- **Fail-open.** If the socket is missing or refuses, or anything above fails, exit 0 with an **empty stdout**.
- **Reply handling.** Print the reply's `stdout` verbatim with no trailing junk, then exit with the reply's `exitCode`.
  - Isla should only ever send exit 0. A non-zero code is never fail-open on Claude when stdout holds valid JSON, and exit 2 means "block" [V] <https://code.claude.com/docs/en/hooks#exit-code-output>.
- **Kill switch.** Honour `ISLA_SKIP_HOOKS=1`: exit 0 before reading stdin. Both competitors have this switch [C].

### 1.4 What the agent does when the hook process dies

- **Claude:** if the hook is killed or times out, its output is discarded and the action follows the normal permission flow [V] <https://code.claude.com/docs/en/hooks#timeouts>.
- **Codex:** same; a hook that fails or times out lets the normal approval proceed [V] <https://learn.chatgpt.com/docs/hooks>.
- **Server side:** Isla must watch for the client socket closing (EOF / `EV_EOF`). When it closes, dismiss that card silently. That is how "the person answered in the terminal" shows up [C] (CodeIsland `handleHookGone`, OVI `removeClient`).

### 1.5 De-duplication

Grok Build (formerly Cursor) runs `~/.claude/settings.json` hooks as well as its own [V] <https://cursor.com/docs/agent/hooks> → <https://docs.grok.com/build/agents-window/reference/third-party-hooks>.

When the helper is invoked as `hook claude …`, it must check the payload:

- If the payload has `cursor_version`, or the env has `GROK_HOOK_EVENT`, set `agent = cursor` or `agent = grok`.
- **Never print a Claude-format decision** for those payloads.
- Prefer to drop the event entirely, because the native Cursor hook already reports it. CodeIsland instead de-dups by SHA-256 of stdin within 5 s [C].

---

## 2. Claude Code (2.1.335)

### 2.1 Config files, scopes and merge [V]

Hook locations, from <https://code.claude.com/docs/en/hooks#hook-locations>:

| File | Scope |
|---|---|
| `~/.claude/settings.json` | All projects. **Isla installs here.** If `CLAUDE_CONFIG_DIR` is set, use `$CLAUDE_CONFIG_DIR/settings.json`. OVI honours that [C]. |
| `.claude/settings.json` | Project, shared |
| `.claude/settings.local.json` | Project, local |
| managed policy | Organisation |
| plugin `hooks/hooks.json` | When the plugin is enabled |
| skill / subagent frontmatter | While the skill or subagent runs |

How sources combine:

- **Hooks merge across levels; they don't override each other.** "user, project, and local settings add their own hooks without removing managed ones" [V].
- **Several handlers per event are fine.** All matching handlers **run in parallel**. An identical handler defined in more than one settings file runs once [V] <https://code.claude.com/docs/en/hooks#hook-handler-fields>.
- **When decisions disagree** on `PreToolUse`: `deny > defer > ask > allow` [V].
- **What blocks Isla's hooks:**
  - `disableAllHooks: true` at an effective level [V] <https://code.claude.com/docs/en/hooks#disable-or-remove-hooks>.
  - `allowManagedHooksOnly` in managed settings [V].
- **Edits are hot-reloaded:** "Direct edits to hooks in settings files are normally picked up automatically by the file watcher" [V].
- **No trust step for user-scope hooks** [V]. Changelog 2.1.x added "a trust dialog warning that says where a folder's hooks are declared", but that applies to project folders <https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md>.
- **Version-gate the event names.** On ≤2.1.331, a settings file that names an event the CLI doesn't know (`PreSkillShellCommand`) "opens a dialog at start" [V] (CHANGELOG).
  - Read `claude --version` and only write events that version supports.
  - CodeIsland gates `StopFailure` (≥ 2.1.78) and `PostToolUseFailure` (≥ 2.1.89) [C].

**Detecting existing user hooks and coexisting with them:**

1. Read `hooks.<Event>[]` groups.
2. Identify Isla's handlers by their command path. That is `HookConfigMerge.isIsla`.
3. Never touch other handlers.
4. Append Isla's group **after** the person's groups. Both competitors do this [C].
5. Back up the file before writing. The existing code writes `settings.json.isla-backup-<stamp>`.
6. Skip the write when the parsed JSON hasn't changed. CodeIsland learned the hard way that random key order otherwise rewrites the file on every launch [C].
7. Refuse to write a file that doesn't parse [C].

### 2.2 Install snippet

Paths with spaces are fine in exec form. Replace `$H` with the absolute helper path.

```json
{
  "hooks": {
    "SessionStart":      [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","SessionStart"],      "timeout": 5 }] }],
    "SessionEnd":        [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","SessionEnd"],        "timeout": 2 }] }],
    "UserPromptSubmit":  [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","UserPromptSubmit"],  "timeout": 5 }] }],
    "PreToolUse":        [{ "matcher": "*", "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PreToolUse"],        "timeout": 5 }] }],
    "PostToolUse":       [{ "matcher": "*", "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PostToolUse"],       "timeout": 5 }] }],
    "PostToolUseFailure":[{ "matcher": "*", "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PostToolUseFailure"],"timeout": 5 }] }],
    "PermissionRequest": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PermissionRequest","--blocking"], "timeout": 86400 }] }],
    "PermissionDenied":  [{ "matcher": "*", "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PermissionDenied"],  "timeout": 5 }] }],
    "Notification":      [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","Notification"],      "timeout": 5 }] }],
    "Stop":              [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","Stop"],              "timeout": 5 }] }],
    "StopFailure":       [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","StopFailure"],       "timeout": 5 }] }],
    "SubagentStart":     [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","SubagentStart"],     "timeout": 5 }] }],
    "SubagentStop":      [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","SubagentStop"],      "timeout": 5 }] }],
    "TaskCreated":       [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","TaskCreated"],       "timeout": 5 }] }],
    "TaskCompleted":     [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","TaskCompleted"],     "timeout": 5 }] }],
    "PreCompact":        [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PreCompact"],        "timeout": 5 }] }],
    "PostCompact":       [{ "hooks": [{ "type": "command", "command": "$H", "args": ["hook","claude","PostCompact"],       "timeout": 5 }] }]
  }
}
```

**Fields** [V] <https://code.claude.com/docs/en/hooks#common-fields>:

- `timeout` is in seconds. The default is 600 for `command`, 30 on `UserPromptSubmit`, and 1.5 s **shared budget** on `SessionEnd`. That budget is raised to the highest per-hook timeout, up to 60.
- `matcher`: `"*"`, `""` or omitted all mean "match everything". Events without matcher support ignore it silently.
- Leave `onFailure` unset. Unset means fail-open; `"block"` would make a crashed helper block every tool [V].
- **Don't** set `async: true` on the blocking hook. `async` would work for observers, but synchronous 5 s hooks keep event order [U]. Isla's ordering logic assumes order; measure the latency first.
- `statusMessage` is optional. On `PermissionRequest` it would show as a spinner while Isla waits.

**Events Isla must never print anything on**, because plain stdout means something on them [V] <https://code.claude.com/docs/en/hooks#exit-code-0>:

| Event | What plain stdout does |
|---|---|
| `SessionStart`, `UserPromptSubmit`, `UserPromptExpansion`, `PostModelSwitch` | Added to Claude's context |
| `PreCompact` | Becomes compaction instructions |

### 2.3 Environment available to the hook process [V]

**Inherited:** the hook inherits Claude Code's environment, minus the `OTEL_*` variables and anything a scrub setting removes <https://code.claude.com/docs/en/hooks#common-input-fields>. So `TERM_PROGRAM`, `ITERM_SESSION_ID`, `TMUX_PANE` and the rest from the launching shell are present.

**Set by Claude:**

| Variable | Meaning |
|---|---|
| `CLAUDE_PROJECT_DIR` | Project root. It stays put when Claude enters a worktree. |
| `CLAUDE_PLUGIN_ROOT`, `CLAUDE_PLUGIN_DATA` | Plugin hooks only |
| `CLAUDE_ENV_FILE` | `SessionStart` only |
| `CLAUDE_CODE_SESSION_ID` | Equals `session_id`; updated on `/clear` <https://code.claude.com/docs/en/env-vars> |
| `CLAUDECODE=1` | Always set |
| `CLAUDE_CODE_CHILD_SESSION=1` | Always set |
| `CLAUDE_EFFORT` | When the model supports effort |
| `CLAUDE_CODE_REMOTE="true"` | In web sessions |
| `CLAUDE_CODE_BRIDGE_SESSION_ID` | While Remote Control is active |

There is **no** `$CLAUDE_MODEL`. Only `SessionStart` may carry `model`.

### 2.4 Events and stdin (real examples from the docs)

**Common fields** [V] <https://code.claude.com/docs/en/hooks#common-input-fields>:

- `session_id`
- `prompt_id`: absent until the first input
- `transcript_path`
- `cwd`
- `scratchpad_dir`
- `permission_mode`: `default|plan|acceptEdits|auto|dontAsk|bypassPermissions`. The **Manual** mode arrives as `"default"`.
- `effort.level`
- `hook_event_name`
- `agent_id` and `agent_type`: inside subagents or teammates, or with `--agent`

**Subagents share the parent's `session_id`.** Key every pending approval by `(session_id, agent_id)` [C]. CodeIsland had a bug here where a subagent's `Read` drained the parent's `rm` approval (#340/#345).

| Event | Fires | Extra fields | Can block |
|---|---|---|---|
| `SessionStart` | New session, resume, `/clear`, compact, fork. Matcher: `startup\|resume\|clear\|compact\|fork` | `source`, optional `model`, `agent_type`, `session_title`. On resume also `seconds_since_last_response`, `context_tokens`, `prompt_cache_likely_expired`, `estimated_cache_write_usd` (≥2.1.251) | No |
| `SessionEnd` | Exit, `/clear`, `/resume` switch. Matcher: `clear\|resume\|logout\|prompt_input_exit\|other` | `reason` | No; output discarded |
| `UserPromptSubmit` | Every prompt, including `/loop` ticks, background-subagent reports and cross-session messages | `prompt`, `session_title` | Yes |
| `PreToolUse` | Before every tool call, except `EndConversation` | `tool_name`, `tool_input`, `tool_use_id`, `mcp_server{name,source}` for MCP (≥2.1.274) | Yes |
| `PermissionRequest` | Right when the permission dialog is about to show | `tool_name`, `tool_input`, `permission_suggestions[]`. **No `tool_use_id`.** | Yes, via JSON `decision` (exit 2 is ignored) |
| `PostToolUse` | After success | `tool_input`, `tool_response`, `tool_use_id`, `duration_ms` | Feedback only |
| `PostToolUseFailure` | Tool threw or MCP error | `error`, `is_interrupt`, `duration_ms` | Feedback only |
| `PermissionDenied` | Auto-mode classifier denied | `reason` | No |
| `Notification` | See §2.7 | `message`, `title?`, `notification_type` | No |
| `SubagentStart` / `SubagentStop` | Subagent spawned or finished | `agent_id`, `agent_type`; Stop adds `agent_transcript_path`, `last_assistant_message`, `stop_hook_active`, `background_tasks`, `session_crons` | Stop can continue the subagent |
| `TaskCreated` / `TaskCompleted` | `TaskCreate` / `TaskUpdate`→completed | `task_id`, `task_subject`, `task_description?`, `teammate_name?` | Yes (exit 2 rolls back). **Never exit 2.** |
| `Stop` | The main agent finished its turn. Not on user interrupt. | `stop_hook_active`, `last_assistant_message`, `background_tasks[]`, `session_crons[]` | Yes (exit 2 continues the turn) |
| `StopFailure` | The turn ended on an API error. Matcher is the `error` value. | `error` ∈ `rate_limit\|authentication_failed\|oauth_org_not_allowed\|account_on_hold\|billing_error\|invalid_request\|model_not_found\|server_error\|max_output_tokens\|cloud_credential_error\|unknown`, plus `error_details?` and `last_assistant_message` (the error text) | No; output ignored |
| `PreCompact` / `PostCompact` | Compaction. Matcher: `manual\|auto` | Pre: `trigger`, `custom_instructions`. Post: `trigger`, `compact_summary` | Pre can block |

Sources: <https://code.claude.com/docs/en/hooks#sessionstart> and the event sections after it.

**Example `PermissionRequest` stdin** [V]:

```json
{
  "session_id": "abc123",
  "transcript_path": "/Users/.../.claude/projects/.../00893aaf-19fa-41d2-8238-13269b9b3ca0.jsonl",
  "cwd": "/Users/...",
  "permission_mode": "default",
  "hook_event_name": "PermissionRequest",
  "tool_name": "Bash",
  "tool_input": { "command": "rm -rf node_modules", "description": "Remove node_modules directory" },
  "permission_suggestions": [
    { "type": "addRules", "rules": [{ "toolName": "Bash", "ruleContent": "rm -rf node_modules" }],
      "behavior": "allow", "destination": "localSettings" }
  ]
}
```

**Example `Stop` stdin** [V]:

```json
{ "session_id": "abc123", "transcript_path": "~/.claude/projects/.../x.jsonl", "cwd": "/Users/...",
  "permission_mode": "default", "hook_event_name": "Stop", "stop_hook_active": false,
  "last_assistant_message": "I've completed the refactoring...",
  "background_tasks": [{ "id": "task-001", "type": "shell", "status": "running", "description": "tail logs", "command": "tail -f /var/log/syslog" }],
  "session_crons": [] }
```

Read `background_tasks` and `session_crons` before deciding the session is "done". When they aren't empty, the session is "paused waiting on background work".

### 2.5 Blocking decision protocol [V]

Source: <https://code.claude.com/docs/en/hooks#permissionrequest-decision-control>.

**Allow:**

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
```

**Deny.** `message` goes to Claude. Set `interrupt: true` to stop Claude entirely.

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The user denied this from Isla.","interrupt":false}}}
```

**Always allow / persist.** `updatedPermissions` takes entries of these types [V] <https://code.claude.com/docs/en/hooks#permission-update-entries>:

- `addRules`, `replaceRules`, `removeRules`, each with `{rules:[{toolName, ruleContent?}], behavior: allow|deny|ask, destination}`
- `setMode`, with `{mode, destination}`
- `addDirectories` and `removeDirectories`, with `{directories, destination}`

`destination` values:

| Value | Writes to |
|---|---|
| `session` | Memory only |
| `localSettings` | `.claude/settings.local.json` |
| `projectSettings` | `.claude/settings.json` |
| `userSettings` | `~/.claude/settings.json` |

How a `ruleContent` is written:

- `Bash(npm test)` → `{toolName:"Bash", ruleContent:"npm test"}`
- The whole tool → omit `ruleContent`.
- **MCP tools:** omit `ruleContent`, otherwise the rule never matches.
- The hook can echo one of `permission_suggestions` back verbatim. That is the best "always" for the CLI, because it matches what the dialog would save, and the CLI's own default is `localSettings`.

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow",
  "updatedPermissions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test"}],"behavior":"allow","destination":"localSettings"}]}}}
```

What the competitors and current Isla code do:

- CodeIsland always uses `destination:"session"`, with `ruleContent:"*"` for Bash and no `ruleContent` for `mcp__*` [C].
- OVI uses the whole tool for the session [C].
- The current `HookReplies.claudeRule` uses the exact Bash command with `session`. Consider offering "this session" and "always in this project" (`localSettings`, from `permission_suggestions`) as two separate buttons.
- `setMode: bypassPermissions` is a no-op unless the session was launched with bypass available [V].

**Modify input.** `decision.updatedInput` applies only with `allow`. It **replaces the whole input**, so include unchanged fields. It is re-checked against deny and ask rules [V].

- Since a 2.1.x release, unknown keys are **dropped** and invalid input denies the call [V] (CHANGELOG: "updatedInput … is now validated like Claude's own input").

**Exit code.** Exit 2 is **not** a decision on `PermissionRequest` [V].

**Timeouts.** With `timeout: 86400`, Claude waits up to a day. Both competitors use 86400 [C]. When it expires, the output is discarded and the normal dialog flow continues [V].

#### 2.5.1 `PermissionRequest` vs blocking `PreToolUse`

| | `PermissionRequest` (recommended) | Blocking `PreToolUse` |
|---|---|---|
| When it fires | Only when Claude is about to ask the person [V] | On **every** tool call, including ones the person's rules or mode already allow [V]. Isla would have to re-implement permission evaluation. |
| Terminal while Isla waits | The dialog can show and be answered at the same time [C] [U]. CodeIsland and OVI both treat "answered in terminal" as the normal case: Claude kills the hook process and the socket closes. The docs only say "whichever decides first applies" for SDK/`--permission-prompt-tool` hosts [V]. | No dialog: the call sits behind the hook (spinner or `statusMessage`). The person *can't* answer in the terminal until the hook returns. |
| `tool_use_id` | Absent, so Isla has to correlate by `(session_id, agent_id, tool_name, tool_input)` [V]/[C] | Present |
| Persist rules | `updatedPermissions` [V] | Not supported. Use `permissionDecision` only, plus `updatedInput`/`additionalContext`. |
| AskUserQuestion / ExitPlanMode | `allow` + `updatedInput` [V] | `permissionDecision:"allow"` + `updatedInput` [V]. Fires *before* `PermissionRequest`. |
| `-p` / headless | Fires; if nobody approves, the call is denied [V] | Fires |
| Auto mode | `updatedInput` from PreToolUse without a decision can be denied by the classifier [V] | — |

**When both the hook and the person answer:**

- If the person answers first, Claude stops waiting on the hook. Whether the process is killed or abandoned is [U]; competitors observe the hook's socket closing [C]. Isla's later reply is never read, so it's harmless. Isla must dismiss the card on EOF.
- As a fallback, also dismiss the card when the same `(session_id, agent_id)` emits `PostToolUse`, `PostToolUseFailure`, `PermissionDenied`, `Stop` or `UserPromptSubmit` for that tool and input. **Answer the stale request with `{}` (no opinion), never "allow"** [C] (CodeIsland CHANGELOG: guessing "allow" once approved a parent's `rm`).
- If Isla answers first, the transcript shows "Allowed by PermissionRequest hook" where the dialog would have been [V] <https://code.claude.com/docs/en/hooks-guide>.

**Use `PreToolUse` only as an observer.** Print nothing and exit 0. Silence doesn't approve anything; "the normal permission flow applies" [V].

**`Notification` (`permission_prompt`)** fires only after the prompt has waited about 6 s **and** the person hasn't typed [V]. Use `PermissionRequest` for an instant "needs you".

### 2.6 Answering AskUserQuestion and ExitPlanMode from outside

Both tools go through `PermissionRequest`. CodeIsland and OVI both answer there [C]. "Returning `allow` alone is not sufficient for these tools"; you must pair it with `updatedInput` [V] <https://code.claude.com/docs/en/hooks#tools-that-require-user-interaction>.

**AskUserQuestion input** [V]:

```json
"tool_input": { "questions": [ { "question": "Which framework?", "header": "Framework",
   "options": [ {"label":"React","description":"Component library"}, {"label":"Vue","description":"Progressive framework"} ],
   "multiSelect": false } ] }
```

There are 1 to 4 questions.

**Answer output.** Echo `questions` back unchanged and add an `answers` map:

- Keyed by the **question text** [V].
- Multi-select labels are joined with commas [V]. OVI uses `", "` [C].
- A free-text "Other" answer is the typed string [U].

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow",
  "updatedInput":{"questions":[{"question":"Which framework?","header":"Framework",
    "options":[{"label":"React","description":"Component library"},{"label":"Vue","description":"Progressive framework"}],
    "multiSelect":false}],
   "answers":{"Which framework?":"React"}}}}}
```

Gotchas:

- `questions` must always be present. CodeIsland notes a crash ("H.map") without it [C].
- Extra keys such as CodeIsland's scalar `answer` or OVI's `annotations` are now dropped by validation [V]/[U].
- "Skip" → `{"behavior":"deny","message":"The user skipped the question."}` [C].
- The same `updatedInput` shape works from `PreToolUse` with `permissionDecision:"allow"` [V].

**ExitPlanMode input.** Claude injects the plan into the input [V] <https://code.claude.com/docs/en/hooks#exitplanmode>:

- `plan` (Markdown)
- `planFilePath`
- `allowedPrompts`, which is deprecated

**Approve the plan.** Echo the input back:

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow",
  "updatedInput":{"plan":"## Refactor auth\n1. …","planFilePath":"/Users/…/plans/refactor-auth.md"}}}}
```

- **Approve and start in accept-edits** [V] <https://code.claude.com/docs/en/hooks-guide>: also return `"updatedPermissions":[{"type":"setMode","mode":"acceptEdits","destination":"session"}]`.
  - Without `setMode`, the hook path "restores whatever permission mode was active before plan mode".
  - It "always keeps the current conversation"; it can't clear context the way the dialog can.
- **Keep planning:** `{"behavior":"deny","message":"<feedback for Claude>"}` [V]/[C].
- **Neither competitor special-cases ExitPlanMode.** Both render a plain allow/deny card [C]. Isla can do better: render `plan` as Markdown in the island.

### 2.7 Notifications, tasks, compaction and failures

**`Notification` types** [V] <https://code.claude.com/docs/en/hooks#notification>:

| Type | When |
|---|---|
| `permission_prompt` | About 6 s after a prompt, and only while the person isn't typing |
| `idle_prompt` | About 60 s after a turn, if nobody typed and no background agent is running |
| `elicitation_dialog`, `elicitation_url_dialog`, `elicitation_complete`, `elicitation_response` | MCP elicitation |
| `auth_success`, `auth_storage_failure` | Sign-in |
| `agent_needs_input`, `agent_completed` | Only while agent view is open |
| `quota_auto_resume_fired`, `quota_auto_resume_stale`, `quota_auto_resume_disabled` | ≥2.1.234 |
| `plugin_notification` | A mod raised a notification |

- **IDE hosts** (VS Code extension, Claude Desktop, i.e. `canUseTool` hosts) send `permission_prompt` after 6 s without the typing deferral [V].
- **Todo / task progress:** 2.1.335 uses the Task tools. Track them with `TaskCreated` and `TaskCompleted`, and with `PostToolUse` on `TaskCreate|TaskUpdate|TaskList`, reading `tool_input`/`tool_response`.
  - In sessions without Task tools, the legacy `TodoWrite` may still appear [V] ("In a session without the Task tools, this event doesn't fire").
  - Match `PostToolUse` on `TodoWrite` and read `tool_input.todos[]` [U].
- **Compaction:** `PreCompact`/`PostCompact` with `trigger`. `SessionStart` fires again with `source:"compact"` [V].
- **Failure:** `StopFailure`, keyed on `error` [V].
  - Rate-limit context comes from the status line's `rate_limits` (§2.8).
  - Claude-side waits show up as the `quota_auto_resume_*` notifications.

### 2.8 Status line: cost, context %, rate limits, and chaining [V]

Source: <https://code.claude.com/docs/en/statusline>.

**Config.** `statusLine` is a **single value, not a list**. The highest-precedence file wins, so a project `.claude/settings.json` can override the user's.

```json
{ "statusLine": { "type": "command", "command": "<abs path> statusline", "padding": 0, "refreshInterval": 5 } }
```

**Fields Isla wants:**

| Field | Notes |
|---|---|
| `session_id`, `session_name`, `transcript_path`, `version` | |
| `model.id`, `model.display_name` | |
| `workspace.current_dir`, `workspace.project_dir` | |
| `cost.total_cost_usd` | Client-side list-price estimate |
| `cost.total_duration_ms`, `cost.total_api_duration_ms` | |
| `cost.total_lines_added`, `cost.total_lines_removed` | |
| `context_window.used_percentage`, `.remaining_percentage`, `.context_window_size`, `.total_input_tokens`, `.current_usage{…}` | `used_percentage` may be `null` early. **On ≥2.1.336 it is the % of the auto-compact window**; for the % of the full window compute `total_input_tokens*100/context_window_size`. |
| `rate_limits.five_hour.{used_percentage,resets_at}`, `rate_limits.seven_day.{…}` | Unix seconds. Only for Pro/Max/Ultra subscribers, after the first response, and each window may be absent. |
| `rate_limits.spend_limit.{used_percentage,resets_at,used_usd?,limit_usd?,period?}` | Behind a gateway |
| `prompt_cache.{warm,hit_ratio,expires_at,…}` | ≥2.1.251 |
| `effort.level`, `fast_mode`, `thinking.enabled`, `pr.{number,url,review_state}` | |

**Run cadence:**

- Once at start and resume.
- Then on each new assistant message, `/compact`, permission-mode change, `refreshInterval`, rate-limit reset and cache expiry.
- Debounced to 300 ms. **An in-flight run is cancelled** when a new trigger arrives.
- It gets `COLUMNS` and `LINES`.
- The status line is hidden during permission prompts.

**Chaining Isla in front of the person's existing status line.** This is OVI's "wrapper mode" [C], reimplemented:

1. **Install:**
   - Read the `statusLine` object at the scope you're writing (user).
   - If its `command` is not Isla's, save the whole object to `~/Library/Application Support/Isla/statusline-original.json`. Don't stash it as an unknown key in `settings.json`; OVI used `_openIslandOriginalStatusLine` [C], but unknown keys risk validation noise [U].
   - Write Isla's `statusLine`, keeping the person's `padding`.
2. **`isla-hook statusline`:**
   - If `ISLA_STATUSLINE_ACTIVE` is set, exit 0. This is the re-entry guard; OVI issue #671 was an infinite self-call [C].
   - Read stdin once.
   - Fire-and-forget it to the socket: `agent:"claude", event:"StatusLine"`, 200 ms connect budget, never wait.
   - If an original exists, run `/bin/sh -c "<original.command>"` with `ISLA_STATUSLINE_ACTIVE=1`, `COLUMNS`/`LINES` passed through and the same stdin bytes. Print its stdout verbatim.
   - Otherwise print a minimal line, or nothing.
   - The whole thing must finish quickly, because a cancelled run shows nothing.
3. **Uninstall:** restore the saved object, or delete `statusLine` if there was none.
4. **Detect a takeover:** if the effective `statusLine` changes to something else (for example via `/statusline`), stop claiming it and don't overwrite it silently.

CodeIsland has **no** status line integration. It reads quota elsewhere (`ClaudeQuotaMonitor`) [C].

### 2.9 Claude gotchas

- **Stdout must be exactly one JSON object** with only whitespace around it [V].
  - With an exit-0 non-JSON or parse failure, the decision is ignored and a "hook failed" notice appears.
  - **Exit 2 with any JSON blocks a `PreToolUse` call even if the JSON says allow** [V].
- **Handlers run in parallel.** Another tool's `PermissionRequest` hook (the person's own) may answer before Isla does. That's fine, and Isla sees EOF.
- **`if` filters** apply only on tool events. A hook with `if` on another event **doesn't run** [V].
- **Cloud and web sessions** don't read `~/.claude/settings.json`, so Isla can't see them [V].
- **`terminalSequence`** (OSC 9/99/777, BEL) lets a hook ring or notify through Claude's own TTY [V]. Isla doesn't need it, but it is the only way a hook can touch the terminal.

---

## 3. Codex CLI (0.173.0)

### 3.1 Config files, scopes, trust and feature flag [V]

Source: <https://learn.chatgpt.com/docs/hooks> (the old URL `developers.openai.com/codex/hooks` redirects there).

**Where hooks live.** Each layer can have a `hooks.json` and/or inline `[hooks]` in `config.toml`:

| Scope | File |
|---|---|
| System | `/etc/codex/hooks.json` |
| User | `$CODEX_HOME/hooks.json` (`~/.codex/hooks.json`). **Isla installs here.** |
| Trusted project | `.codex/hooks.json`, every directory from the repo root to the cwd |
| Managed | `requirements.toml` `[hooks]` |
| Plugins | `hooks/hooks.json` |

**How sources combine:**

- All matching hooks from all sources run, and **command hooks run concurrently**.
- "If two files register the same command for an event, Codex can run it twice."
- If one layer has both `hooks.json` and inline TOML, both load and Codex warns. Use only `hooks.json`.

**Feature flag.** `[features] hooks = true` is on by default in 0.173: `codex features list` → `hooks stable true`.

- The deprecated alias is `codex_hooks`.
- Only make sure the person hasn't set `hooks = false`.
- Admins can force it off with `allow_managed_hooks_only = true`.
- Older CLIs need the flag written:
  - CodeIsland writes `features.hooks = true` with a TOML-preserving edit [C].
  - OVI picks `hooks` vs `codex_hooks` from `codex features list` [C].

**Trust (mandatory, manual).** "Non-managed hooks must be reviewed and trusted before they run… Codex records trust against the hook's current hash, so new or changed hooks are marked for review and skipped until trusted."

- The person runs **`/hooks`** in the Codex TUI. In the desktop app it is **Review hooks** or **Settings > Hooks**.
- At startup Codex warns that hooks need review.
- CodeIsland says the trust hashes are stored under `[hooks.state]` in `config.toml` [C].
- `--dangerously-bypass-hook-trust` covers one invocation only [V]. Don't use it.
- **Do not forge trust entries.**

What trust means for Isla:

- Write `hooks.json` **once**, with **stable command strings**. Use a fixed helper path that doesn't change on app updates; copy the new binary over the same path.
- Any change to a command string, timeout or matcher triggers another review [V] ("new or changed hooks"). For non-plugin hooks the hash covers the definition, not the script bytes; only plugin script changes force re-review [V]/[U].
- Show an in-app hint: "Open Codex and run `/hooks` → trust Isla".

**Detecting existing hooks and coexisting.** Same JSON shape as Claude: `{"hooks":{"Event":[{"matcher":…,"hooks":[{type,command,timeout,statusMessage}]}]}}`.

- Merge the same way as `HookConfigMerge`.
- The top-level `description` key is allowed.

### 3.2 Install snippet (`~/.codex/hooks.json`)

```json
{
  "description": "Isla notch integration (managed by Isla)",
  "hooks": {
    "SessionStart":      [{ "matcher": "startup|resume|clear|compact|fork", "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex SessionStart", "timeout": 5 }] }],
    "SessionEnd":        [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex SessionEnd", "timeout": 3 }] }],
    "UserPromptSubmit":  [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex UserPromptSubmit", "timeout": 5 }] }],
    "PreToolUse":        [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex PreToolUse", "timeout": 5 }] }],
    "PostToolUse":       [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex PostToolUse", "timeout": 5 }] }],
    "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex PermissionRequest --blocking", "timeout": 86400 }] }],
    "PreCompact":        [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex PreCompact", "timeout": 5 }] }],
    "PostCompact":       [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex PostCompact", "timeout": 5 }] }],
    "SubagentStart":     [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex SubagentStart", "timeout": 5 }] }],
    "SubagentStop":      [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex SubagentStop", "timeout": 5 }] }],
    "Stop":              [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex Stop", "timeout": 5 }] }],
    "Interrupt":         [{ "hooks": [{ "type": "command", "command": "'/ABS/isla-hook' hook codex Interrupt", "timeout": 3 }] }]
  }
}
```

- `timeout` is in seconds; the default is 600.
- **`SessionEnd` and `Interrupt` default to 1 s, with a maximum of 3** [V].
- `matcher` is a regex.
- The command runs as `$SHELL -lc <command>`, so single-quote the path.

The two competitors differ on which events they install:

- **CodeIsland** installs all twelve events, PermissionRequest at 86400 [C].
- **OVI** installs only SessionStart (`startup|resume`), UserPromptSubmit, PermissionRequest (3600) and Stop. It skips Pre/PostToolUse "because they spam the log" [C].
- **Recommendation:** keep Pre/PostToolUse for the live activity line, and accept the extra process spawns.

`PreModelRequest` and `PostModelRequest` also exist. They fire per model attempt and carry `status` and `token_usage`, which could feed a cost meter [V]. Optional.

### 3.3 Environment

- **What the hook gets:** an env-cleared process that replays the **session's environment snapshot**, plus per-hook overrides, minus "non-inheritable" names [V] (`command_runner.rs` → `env_clear()` + `environment` + `env`; `protocol/src/shell_environment.rs`).
  - In practice that means Codex's launch environment, including `TERM_PROGRAM` and friends [U]. Verify with a probe hook (§10).
- **Plugin hooks** also get `PLUGIN_ROOT`, `PLUGIN_DATA`, `CLAUDE_PLUGIN_ROOT` and `CLAUDE_PLUGIN_DATA` [V].
- **No `CODEX_*` session variable is documented for hooks.** Use `session_id` and `turn_id` from stdin. Tools get `CODEX_THREAD_ID` (exec env), but hooks may not [U].
- **Shared daemon caveat.** CodeIsland says Codex CLI ≥0.157 runs every session's hooks inside a shared app-server daemon [C]. If so:
  - `ppid` and ancestors point at the daemon, not the TUI.
  - The terminal must be identified from env vars, or from `cwd` plus the TUI process list.
  - CodeIsland sets `_ppid = 0` for Codex so it never kills the "orphan" [C].
  - `codex features list` shows `daemon_auto_start stable true` [V], which is consistent with this.

### 3.4 Events and stdin [V]

**Common fields:** `session_id` (subagents use the parent's), `transcript_path|null`, `cwd`, `hook_event_name`, `model`. Turn-scoped events add `turn_id`.

**`permission_mode`** ∈ `default|acceptEdits|plan|dontAsk|bypassPermissions`. It appears on SessionStart, PreToolUse, PermissionRequest, PostToolUse, UserPromptSubmit, SubagentStart, SubagentStop, Stop and Interrupt.

**Wire schemas:** <https://github.com/openai/codex/tree/main/codex-rs/hooks/schema/generated>. `main` may be ahead of 0.173.

`permission-request.command.input` requires:

- `cwd`, `hook_event_name`, `model`, `permission_mode`, `session_id`
- `tool_input` (any JSON), `tool_name`, `transcript_path`, `turn_id`
- `agent_id` and `agent_type` are optional
- `additionalProperties:false`

Example:

```json
{ "session_id": "thr_123", "turn_id": "turn_9", "transcript_path": "/Users/u/.codex/sessions/…/rollout.jsonl",
  "cwd": "/Users/u/proj", "hook_event_name": "PermissionRequest", "model": "gpt-5.5-codex",
  "permission_mode": "default", "tool_name": "Bash",
  "tool_input": { "command": "git push origin main", "description": "Push requires network access" } }
```

The values above are illustrative; the fields come from the schema [V]/[U].

| Event | Extra input | Isla use |
|---|---|---|
| `SessionStart` | `source` ∈ `startup\|resume\|clear\|compact\|fork` | Session appears |
| `SessionEnd` | `reason` (always `other`). Also fires after 30 min idle with no client attached | Session gone |
| `UserPromptSubmit` | `turn_id`, `prompt` | Working |
| `PreToolUse` | `turn_id`, `tool_name` (`Bash` for shell/`exec_command`, `apply_patch` (matcher aliases Edit/Write), `mcp__s__t`, local function tools such as `update_plan`; `spawn_agent` also matches `Agent`), `tool_use_id`, `tool_input` | Activity line. **Hosted tools such as WebSearch don't fire it.** |
| `PermissionRequest` | `turn_id`, `tool_name`, `tool_input`, `tool_input.description?` | Approval card |
| `PostToolUse` | Also `tool_response`. Fires after non-zero Bash exits too | Activity |
| `PreCompact` / `PostCompact` | `turn_id`, `trigger` (`manual\|auto`) | Compacting |
| `SubagentStart` / `SubagentStop` | `agent_id`, `agent_type`; Stop adds `agent_transcript_path`, `stop_hook_active`, `last_assistant_message` | Subagents |
| `Stop` | `turn_id`, `stop_hook_active`, `last_assistant_message` | Turn finished |
| `Interrupt` | `turn_id`, `permission_mode` | Person pressed Esc |
| `PreModelRequest` / `PostModelRequest` | `turn_id`, `agent_id?`, Post: `status` ∈ `completed\|failed\|cancelled`, `error`, `token_usage` | **Failure signal**: there is no `StopFailure` in Codex; use `PostModelRequest.status == failed` |

**Todo progress:** Codex's plan tool is `update_plan`. Read it with a `PostToolUse` matcher `^update_plan$`, from `tool_input.plan[]` [V] (tool coverage table) / [U] (shape).

**Legacy `notify`:** `notify = ["prog", …]` in `config.toml` receives **one JSON argument** for `agent-turn-complete`, with `thread-id`, `turn-id`, `cwd`, `input-messages` and `last-assistant-message` [V] <https://learn.chatgpt.com/docs/config-file/config-advanced>. Hooks supersede it. Don't use it, and never overwrite a person's existing `notify`.

### 3.5 Blocking decision protocol [V]

**`PermissionRequest`, allow:**

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
```

**Deny:**

```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The user denied this from Isla."}}}
```

**No opinion:** print nothing, exit 0. The normal approval prompt continues.

When several hooks answer, **any deny wins**. Otherwise one allow approves *without showing the prompt*.

**`updatedInput`, `updatedPermissions` and `interrupt:true` "fail closed today"** [V]. Never send them, not even `null`. Schema: `permission-request.command.output.schema.json`.

**"Always allow" for Codex.** There is no hook field for it. The options:

- **Command rule (next sessions):** append a Starlark rule to `~/.codex/rules/isla.rules`. Codex scans `rules/` at startup and "Restart Codex" is required [V] <https://learn.chatgpt.com/docs/agent-configuration/rules>.

  ```python
  # Added by Isla ("Always allow")
  prefix_rule(pattern = ["git", "push"], decision = "allow", justification = "Allowed from Isla")
  ```

- **MCP tools:** CodeIsland writes `approval_mode = "approve"` under `[mcp_servers.<id>.tools.<tool>]` [C].
  - Writing tool tables for a server that has **no transport** makes Codex reject the whole `config.toml` (CodeIsland #316) [C].
- **This session:** Isla answers future matching requests itself [C].
- The TUI's own "always" writes `~/.codex/rules/default.rules` [V]. Don't edit that file; use `isla.rules`.
- **Auto-review mode:** when the turn's reviewer is `auto_review`/`guardian_subagent`, answer `{}` (no opinion) and let Codex decide [C].

**`PreToolUse` in Codex:**

| To do this | Return |
|---|---|
| Deny | `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"…"}}`, or legacy `{"decision":"block","reason":"…"}`, or exit 2 with the reason on stderr |
| Rewrite | `permissionDecision:"allow"` + `updatedInput` (Bash/`apply_patch` need a string `command`) |

- `"ask"`, `continue:false`, `stopReason` and `suppressOutput` are **unsupported**. Codex marks the hook failed and continues.
- **Isla prints nothing on `PreToolUse`.**

**Timeouts:** a `PermissionRequest` hook at 86400 waits. On timeout or failure, the normal approval flow runs [V].

**Terminal while waiting:** "an `allow` lets the request proceed without surfacing the approval prompt". This implies the TUI prompt is **not** shown while hooks are still deciding [U]. If true, the person *can't* answer in the terminal until Isla answers or the hook times out.

- Verify this (§10).
- If confirmed, give the Codex card a visible "Answer in terminal" button that replies `{}` (no opinion), so the TUI prompt appears.
- Or use a shorter timeout, for example 300 s. OVI uses 3600 [C].

### 3.6 Questions: `request_user_input` and plan

- **Hooks can't answer `request_user_input`.**
  - `PreToolUse` may *see* it as a local function tool named `request_user_input` [U], but it can only deny or rewrite arguments, not supply answers.
  - `codex features list` shows `default_mode_request_user_input  under development  false`, which suggests it's offered mainly in plan/collaboration modes [U].
- **The only answer path is app-server JSON-RPC** [V]. Schema from `codex app-server generate-json-schema --out <dir>`:
  - Server→client request **`item/tool/requestUserInput`**. Params: `{threadId, turnId, itemId, isBlocking, autoResolutionMs?(deprecated), questions:[{id, header, question, isOther, isSecret, options:[{label, description}]|null}]}`.
  - Response: `{"answers": {"<question.id>": {"answers": ["<label or text>"]}}}`.
  - Approvals over the same channel: `item/commandExecution/requestApproval` → `{"decision": "accept" | "acceptForSession" | {"acceptWithExecpolicyAmendment":{"execpolicy_amendment":[…]}} | {"applyNetworkPolicyAmendment":{…}} | "decline" | "cancel"}`, `item/fileChange/requestApproval`, `item/permissions/requestApproval` and `mcpServer/elicitation/request`. The legacy names are `execCommandApproval` and `applyPatchApproval`.
- **How CodeIsland uses the app-server** (`AppState+CodexAppServer.swift`) [C]:
  - It spawns `codex app-server --listen stdio://`, or connects to `$CODEX_HOME/app-server-control/app-server-control.sock` when `CODEX_APP_SERVER_USE_LOCAL_DAEMON=1`.
  - Handshake: `initialize {clientInfo:{name,version}, capabilities:{experimentalApi:true}}`, then `initialized`, `thread/loaded/list`, `thread/resume {threadId, excludeTurns:true}`.
  - It answers `item/tool/requestUserInput`. Skip is `{"answers":{}}`.
  - **This only works for Codex Desktop / ChatGPT-app threads.** CodeIsland has no path for the CLI TUI.
  - **OVI** only *observes* `request_user_input` by tailing `~/.codex/sessions/**/rollout*.jsonl` [C].
- **Recommendation for v1:** show "Codex is asking you something" and jump to the terminal. Answering from the island via app-server is a v2 experiment [U]. It depends on whether a second client attached to the shared daemon receives server requests for TUI-owned threads.
- **Plan approval:** Codex has no ExitPlanMode equivalent hook. Plan mode ends through `request_user_input` or the person's next prompt [U].

### 3.7 Codex gotchas

- Stdout must be clean JSON. `Stop`, `SubagentStop` and `Interrupt` reject plain text; empty output is fine [V].
- `SessionEnd` and `Interrupt` are capped at 3 s and always synchronous [V].
- **Never append a second `[features]` table.** CodeIsland 1.0.35 broke configs this way (#354) [C].
- The CLI also takes `--dangerously-bypass-hook-trust`. Isla never needs it.

---

## 4. Cursor, now **Grok Build** (Agents Window desktop app + Terminal UI)

**Surprise:** Cursor's desktop app was renamed **Grok Build** on 2026-11-30. `cursor.com/docs/*` redirects to `docs.grok.com/build/*` [V]. Sources:

- <https://winbuzzer.com/2026/12/01/cursor-becomes-grok-build-with-a-rebuilt-ai-coding-workspace-xcxwbn/>
- <https://testingcatalog.com/cursor-becomes-grok-build-with-a-rewritten-agents-window>
- <https://thenewstack.io/spacex-cursor-grok-build/>

Config paths still say `.cursor`. Existing `agent` CLI automations "keep working" [U] (press reports).

### 4.1 Agents Window (desktop) [V]

Source: <https://docs.grok.com/build/agents-window/hooks.md>.

**Files**, highest priority first:

1. Enterprise: `/Library/Application Support/Cursor/hooks.json`
2. Team: dashboard
3. Project: `<root>/.cursor/hooks.json`, which needs a trusted workspace
4. User: `~/.cursor/hooks.json`. **Isla installs here.**
5. Plugins

Then the Claude files, when "Include Third-Party Plugins, Skills, and Other Configs" is on, which is the default:

6. `.claude/settings.local.json`
7. `.claude/settings.json`
8. `~/.claude/settings.json`

**Merge rules:** all matching hooks run. `deny` > `ask` > `allow`. `user_message`/`agent_message` are concatenated; for other fields the last one wins. Files are hot-reloaded.

**Shape:**

- `{"version":1,"hooks":{"<camelCaseEvent>":[{"command":"…","timeout":N,"matcher":"regex","failClosed":false,"loop_limit":5}]}}`
- `timeout` is in seconds, defaulting to "platform default".
- User hooks run with cwd `~/.cursor/`.

**Install snippet (observe-only):**

```json
{
  "version": 1,
  "hooks": {
    "sessionStart":       [{ "command": "'/ABS/isla-hook' hook cursor sessionStart" }],
    "sessionEnd":         [{ "command": "'/ABS/isla-hook' hook cursor sessionEnd" }],
    "beforeSubmitPrompt": [{ "command": "'/ABS/isla-hook' hook cursor beforeSubmitPrompt" }],
    "postToolUse":        [{ "command": "'/ABS/isla-hook' hook cursor postToolUse" }],
    "postToolUseFailure": [{ "command": "'/ABS/isla-hook' hook cursor postToolUseFailure" }],
    "afterShellExecution":[{ "command": "'/ABS/isla-hook' hook cursor afterShellExecution" }],
    "afterFileEdit":      [{ "command": "'/ABS/isla-hook' hook cursor afterFileEdit" }],
    "subagentStop":       [{ "command": "'/ABS/isla-hook' hook cursor subagentStop" }],
    "preCompact":         [{ "command": "'/ABS/isla-hook' hook cursor preCompact" }],
    "afterAgentResponse": [{ "command": "'/ABS/isla-hook' hook cursor afterAgentResponse" }],
    "stop":               [{ "command": "'/ABS/isla-hook' hook cursor stop" }]
  }
}
```

**Common stdin:**

- `conversation_id`, `generation_id`, `model`, `model_id?`, `model_params?`
- `hook_event_name`, `cursor_version`, `workspace_roots[]`, `user_email`, `transcript_path`
- Tool events add `tool_name` (`Shell|Read|Write|Grep|Delete|Task|MCP:<tool>`), `tool_input`, `tool_use_id` and `cwd`.

Per-event fields:

| Event | Fields |
|---|---|
| `stop` | `{status: completed\|aborted\|error, loop_count}` |
| `sessionEnd` | `{session_id, reason: completed\|aborted\|error\|window_close\|user_close, duration_ms, is_background_agent, final_status, error_message?}` |
| `preCompact` | `{trigger, context_usage_percent, context_tokens, context_window_size, message_count, messages_to_compact, is_first_compaction}`. This gives a free context-% signal. |
| `subagentStart` / `subagentStop` | `subagent_type`, `status`, `summary`, `modified_files[]`, … |

**Env vars:**

- `CURSOR_PROJECT_DIR`, `CURSOR_VERSION`, `CURSOR_USER_EMAIL?`, `CURSOR_TRANSCRIPT_PATH?`, `CURSOR_CODE_REMOTE?`, `CURSOR_PLUGIN_ROOT?`
- `CLAUDE_PROJECT_DIR` (alias)
- Variables returned by a `sessionStart` hook's `env`
- **No terminal variables:** the IDE spawns the hooks.

**Blocking protocol (documented, not used by Isla v1):**

- `preToolUse`: `{"permission":"allow"|"deny","user_message":"…","agent_message":"…","updated_input":{…}}`. `"ask"` is accepted but not enforced.
- `beforeShellExecution` and `beforeMCPExecution`: `{"permission":"allow"|"deny"|"ask","user_message":"…","agent_message":"…"}`.
- `subagentStart`: allow or deny.
- Exit 2 denies.
- **On permission hooks, invalid JSON or a schema mismatch blocks the action (fail-closed).** Crashes and timeouts fail open unless `failClosed:true`.

**Why observe-only.** CodeIsland deliberately prints nothing for every Cursor payload: "on a permission step an answer it cannot use blocks the tool" [C].

- Cursor has **no "permission requested" or notification event**. A `before*` hook that waits for Isla would hold **every** shell or MCP call, including those Cursor would auto-run.
- There is also **no AskUserQuestion-style hook.** CodeIsland shows a "answer in Cursor" hint card [C].
- If v2 wants approvals:
  - Install `beforeShellExecution` with a narrow `matcher` and an explicit `timeout`.
  - Answer with `{"permission":"allow"|"deny"}`.
  - On "no opinion", print `{"permission":"ask"}`, which forces Cursor's own prompt. **Never print empty output there** [U]: CodeIsland claims empty output = no decision [C], but the docs say schema mismatch blocks.

**Claude replay.** Grok Build reads `~/.claude/settings.json`, so Isla's Claude hooks fire in Cursor sessions. The payload carries `cursor_version`; drop those (§1.5).

### 4.2 Grok Build Terminal UI (successor of `cursor-agent`) [V]

Source: <https://docs.grok.com/build/features/hooks.md>.

**Files:**

- `~/.grok/hooks/*.json` and `<project>/.grok/hooks/*.json`. Project hooks need `/hooks-trust`; the decision is stored in `~/.grok/trusted_folders.toml`.
- It **also reads** `.claude/settings.json` and `.cursor/hooks.json`, including camelCase names.

**Events** (PascalCase): SessionStart, SessionEnd, UserPromptSubmit, PreToolUse, PostToolUse, PostToolUseFailure, PermissionDenied, Stop, StopFailure, Notification, SubagentStart, SubagentStop, PreCompact, PostCompact.

**Stdin** is camelCase: `hookEventName`, `sessionId`, `cwd`, `workspaceRoot`, `toolName`, `toolInput`.

**Env:** `GROK_HOOK_EVENT`, `GROK_HOOK_NAME`, `GROK_SESSION_ID`, `GROK_WORKSPACE_ROOT`.

**Timeouts:** 5 s default (`PreToolUse` included); 600 s for PostToolUse, Stop and SubagentStop; 1.5 s for SessionEnd.

**Decisions:** only `PreToolUse` (`{"decision":"deny","reason":"…"}`) and `UserPromptSubmit` can block. Everything fails open.

**Isla's handling:** because it imports the Claude and Cursor files, Isla gets these events "for free" through its Claude and Cursor hooks.

- The helper detects `GROK_HOOK_EVENT` and tags `agent = grok`.
- It runs observe-only and prints nothing.
- No separate install is needed. A native `~/.grok/hooks/isla.json` is optional for v2.

---

## 5. Gemini CLI [V]

Sources: <https://geminicli.com/docs/hooks> and <https://geminicli.com/docs/hooks/reference>, plus source `packages/core/src/hooks/hookRunner.ts`, `scheduler/scheduler.ts` and `services/environmentSanitization.ts` in <https://github.com/google-gemini/gemini-cli>.

### 5.1 Config

**Files**, highest priority first: project `.gemini/settings.json`, user `~/.gemini/settings.json` (**Isla installs here**), system `/etc/gemini-cli/settings.json`, then extensions. Hooks from all of them merge.

**Shape:** `{"hooks":{"<Event>":[{"matcher":"…","sequential":false,"hooks":[{"type":"command","command":"…","name":"isla","timeout":<ms>,"description":"…"}]}]}}`.

- **`timeout` is in milliseconds**, default 60000.
- Tool matchers are regexes; lifecycle matchers are exact strings.

**Enable / trust:**

- `hooksConfig.enabled` defaults to `true`. `hooksConfig.disabled` is a list of names.
- `/hooks panel`, `/hooks enable|disable <name>`.
- **Project** hooks are fingerprinted, and a change re-warns. User hooks don't need trust.

**Install snippet:**

```json
{ "hooks": {
  "SessionStart": [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini SessionStart", "timeout": 5000 }] }],
  "SessionEnd":   [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini SessionEnd",   "timeout": 2000 }] }],
  "BeforeAgent":  [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini BeforeAgent",  "timeout": 5000 }] }],
  "AfterAgent":   [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini AfterAgent",   "timeout": 5000 }] }],
  "BeforeTool":   [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini BeforeTool",   "timeout": 5000 }] }],
  "AfterTool":    [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini AfterTool",    "timeout": 5000 }] }],
  "Notification": [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini Notification", "timeout": 5000 }] }],
  "PreCompress":  [{ "matcher": "*", "hooks": [{ "type": "command", "name": "isla", "command": "'/ABS/isla-hook' hook gemini PreCompress",  "timeout": 5000 }] }]
} }
```

### 5.2 Events and stdin

**Common fields:** `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `timestamp` (ISO).

| Event | Fields |
|---|---|
| `SessionStart` | `source` ∈ `startup\|resume\|clear` |
| `SessionEnd` | `reason` ∈ `exit\|clear\|logout\|prompt_input_exit\|other`. Best effort: the CLI doesn't wait. |
| `BeforeAgent` | `prompt`. This is "prompt submitted". |
| `AfterAgent` | `prompt`, `prompt_response`, `stop_hook_active`. This is "turn finished". |
| `BeforeTool` | `tool_name` (`run_shell_command`, `read_file`, `write_file`, `replace`, `mcp_<server>_<tool>`…), `tool_input`, `mcp_context?`, `original_request_name?` |
| `AfterTool` | Adds `tool_response{llmContent, returnDisplay, error?}` |
| `Notification` | `notification_type` (`"ToolPermission"`), `message`, `details{…}`. **This is the "needs you" signal.** Observe-only. |
| `PreCompress` | `trigger` ∈ `auto\|manual`. Async/advisory. |
| `BeforeModel`, `AfterModel`, `BeforeToolSelection` | Not needed. `AfterModel` fires per streamed chunk; avoid it. |

There is no subagent, failure or todo event.

- **Failure:** `AfterAgent` with an error in `prompt_response`, or nothing at all [U].
- **Todos:** `AfterTool` on `write_todos` [U].

**Env** (`hookRunner.ts`):

- `GEMINI_PROJECT_DIR`, `GEMINI_PLANS_DIR`, `GEMINI_SESSION_ID`, `GEMINI_CWD`, `CLAUDE_PROJECT_DIR`, plus the sanitized process env.
- Sanitization keeps everything **except** names matching `/TOKEN|SECRET|PASSWORD|PASSWD|KEY|AUTH|CREDENTIAL|CREDS|PRIVATE|CERT/i`, a blocklist, and secret-looking values.
- Under "strict" mode (`GITHUB_SHA` set or `SURFACE=Github`), only an allowlist survives.
- So `TERM_PROGRAM`, `ITERM_SESSION_ID`, `TMUX_PANE`, `KITTY_*` and `WEZTERM_PANE` normally reach the hook.

### 5.3 Decisions [V]

**Outputs:**

- `{"decision":"allow"|"deny"|"block"|"ask", "reason":"…", "systemMessage":"…", "continue":bool, "hookSpecificOutput":{"tool_input":{…}}}`
- Exit 2 blocks (BeforeTool), retries (AfterAgent), or aborts the turn.
- **Non-JSON stdout → "Allow" plus the text shown as a systemMessage**, so pollution is visible to the person.

### 5.4 Why Gemini is observe-only

`scheduler.ts` runs `evaluateBeforeToolHook` first, then **always** runs `checkPolicy`:

- A hook `"deny"` blocks.
- A hook `"ask"` forces the prompt.
- A hook **`"allow"` does not override policy.** If policy says ASK_USER, Gemini still shows its own confirmation.

So an island "Allow" can't approve; it only stops blocking. CodeIsland makes `BeforeTool` blocking and answers `{"decision":"allow"}` [C]. Per the current source, that path still double-prompts [U] (gemini isn't installed here; test on the installed version).

**Recommendation:**

- `BeforeTool`: fire-and-forget; print nothing.
- `Notification`/`ToolPermission`: needs-you card with jump-to-terminal.
- Optional "Deny from Isla" in v2 would need `BeforeTool` blocking on **every** tool, which is a bad trade.

---

## 6. OpenCode [V]

Sources: <https://opencode.ai/docs/plugins.md>, <https://opencode.ai/docs/build/plugins.md>, <https://opencode.ai/docs/build/plugins/server.md>, <https://opencode.ai/docs/build/plugins/migrate-v1.md>, and source `packages/schema/src/permission.ts`, `form.ts` and `session-status-event.ts` in <https://github.com/anomalyco/opencode> (the old `sst/opencode` redirects there).

### 6.1 Install

**OpenCode 2:** **direct `.js`/`.ts` files in `~/.config/opencode/plugins/` are auto-discovered.** Install by writing `~/.config/opencode/plugins/isla.js`, with **no config edit**.

- Configured *local paths* in `plugins` "must be directories. A path to a single file is skipped."
- That means CodeIsland's `"plugin": ["file:///…/codeisland.js"]` ref is a no-op on v2 [V]/[C]. It targets 1.x.
- The config key is **`plugins`** (plural). Arrays merge across `~/.config/opencode/opencode.jsonc`, `./opencode.jsonc` and `./.opencode/opencode.jsonc`.
- `"-isla"` in `plugins` disables it.
- Changes hot-reload.
- Only install if `~/.config/opencode` exists. Don't create the tool's home directory [C].

**OpenCode 1.x:** `plugin` array or the plugin directory. CodeIsland supports both by exporting `server()` (v1) and `id`/`setup()` (v2) from one object [C]. The OpenCode docs describe the same pattern ("Support V1") [V].

### 6.2 Events and decisions (V2 API)

**Subscribe** with `ctx.event.subscribe({ types: [...] , signal })`. The relevant event types are [V] (schema):

| Event | Payload |
|---|---|
| `permission.asked` | `{id: "per_…", sessionID, action, resources[], save?[], metadata?, source?{type:"tool",messageID,id}, message?}` |
| `permission.replied` | `{sessionID, requestID, reply: "once"\|"always"\|"reject"}`. **Use it to dismiss a card answered in the TUI.** |
| `form.created` | `{form}` |
| `form.replied` | `{id, sessionID, answer}` |
| `form.cancelled` | `{id, sessionID}` |
| `session.status` | `idle\|busy\|retry` |
| `session.idle` | Turn finished |

Forms are OpenCode 2's questions.

**Answer a permission:** `await ctx.permission.reply({ sessionID, requestID, decision: "once" | "always" | "reject" })` [V] (docs show `decision: "once"`; schema `Permission.Reply` = once/always/reject).

- `"always"` stores the request's `save` patterns: "`save` lists the patterns stored when the user chooses to always allow".
- **Don't** use `ctx.permission.hook("evaluate")` to wait for Isla. It would hold the action *before* the TUI prompt is published, so the person couldn't answer in the terminal. Use `evaluate` only for instant policy.

**Answer a question (form):** CodeIsland posts to `/api/session/:id/form/:formID/reply` (v2) or `/question/{id}/reply` with `string[]` per question (v1) [C]. The typed `ctx` method isn't documented on the pages read [U].

**V1 equivalents** [C] (CodeIsland plugin v12):

- `permission.asked` → `POST /permission/{requestID}/reply {reply, message}`
- `question.asked` → `POST /question/{id}/reply`; reject at `/question/{id}/reject`
- `permission.replied` / `question.replied` → dismiss the card
- V1→V2 mapping: `permission.ask` hook → `ctx.permission.hook("evaluate")`; the `event` hook → `ctx.event.subscribe()` [V]

### 6.3 Transport from the plugin to Isla

The plugin runs **inside the OpenCode server process**:

- **Fire-and-forget events:** `node:net` connect to the socket and write one envelope line plus `\n`.
- **Waiting for a decision:** keep the same connection open and read the reply line. Isla's reply carries the decision, and the plugin calls `ctx.permission.reply`.
- CodeIsland instead `execFile`s its bridge binary for blocking calls. Its reason: Node's half-close made Apple's NWConnection drop the message [C]. Isla's `UnixSocket` reads to `\n`, not EOF, so don't half-close before the reply arrives.

**Terminal identity.** OpenCode 2 can run as a shared service. When it does, `process.env` in the server is the daemon's, not the terminal's [C] (CodeIsland sets `_ppid = 0` for "OpenCode 2's shared service").

- V1: CodeIsland copies the terminal env through the `shell.env` hook [C].
- V2: use a TUI part (`./tui`, runs in the terminal process) to report `TERM_PROGRAM`, `TMUX_PANE` and friends to Isla keyed by session [U], or fall back to `cwd` matching.

**Skeleton** (no `@opencode/plugin` import, so a bare `.js` file loads):

```js
// ~/.config/opencode/plugins/isla.js — managed by Isla
import net from "node:net"; import os from "node:os"; import path from "node:path";
const SOCK = path.join(os.homedir(), "Library/Application Support/Isla/run/isla.sock");
function send(envelope, wait) { /* connect, write JSON+"\n"; if wait, resolve(first line) else end(); on error resolve(null) */ }
const plugin = {
  id: "isla",
  async setup(ctx) {
    const ac = new AbortController();
    (async () => {
      for await (const e of ctx.event.subscribe({ signal: ac.signal,
          types: ["permission.asked","permission.replied","form.created","form.replied","form.cancelled","session.status","session.idle"] })) {
        if (e.type === "permission.asked") {
          const r = await send(env("opencode", "permission.asked", e, true), true);   // null → leave it to the TUI
          const d = r && JSON.parse(JSON.parse(r).stdout || "null")?.decision;     // "once" | "always" | "reject"
          if (d) await ctx.permission.reply({ sessionID: e.properties?.sessionID ?? e.sessionID, requestID: e.properties?.id ?? e.id, decision: d }).catch(() => {});
        } else send(env("opencode", e.type, e, false), false);
      }
    })().catch(() => {});
    return () => ac.abort();
  },
  async server() { return { event: async ({ event }) => { /* v1 path, mirrors CodeIsland's mapping */ } }; },
};
export default plugin;
```

The exact event envelope shape (`e.properties` vs top-level) is [U]. Log one event before relying on it.

---

## 7. Competitor comparison (what to copy, what to avoid)

| Topic | CodeIsland (MIT) | Open Vibe Island (GPL) | Isla |
|---|---|---|---|
| Helper | `~/.codeisland/codeisland-bridge` (copied out of the app, 0700). Claude goes through `codeisland-hook.sh` with an `nc` fallback [C]. | `~/Library/Application Support/OpenIsland/bin/OpenIslandHooks` [C] | Stable copied path, exec form for Claude |
| Socket | `/tmp/codeisland-<uid>.sock`, one JSON per connection, terminated by half-close, always answers `{}` [C] | NDJSON envelopes with a `hello` first [C] | Existing NDJSON `HookEnvelope`/`HookReply` |
| Claude approvals | `PermissionRequest` 86400. Others at 5 s; Notification at 86400 [C] | `PermissionRequest` 86400, matcher `*` [C] | Same |
| Claude allow JSON | `{"behavior":"allow"}` [C] | Echoes `updatedInput` = original input, adds `continue:true`, `suppressOutput:true` [C] | Plain allow; `updatedInput` only when answering |
| Always allow | `addRules` session; Bash `ruleContent:"*"`; MCP without `ruleContent` [C] | `addRules` session, whole tool [C] | Offer session plus `localSettings` from `permission_suggestions` |
| AskUserQuestion | `updatedInput` = input + `answers{questionText:label}` (+`answer`) [C] | Same + `annotations` [C] | input + `answers` only |
| ExitPlanMode | Plain card [C] | Plain card [C] | Render the plan, offer "approve + accept edits" |
| Terminal answered | Socket EOF + same-agent activity → reply `{}` [C] | Next event clears the card; socket close [C] | Both; key by `agent_id` |
| Codex | All events. PermissionRequest 86400. Always → `rules/codeisland.rules`. Questions only via app-server for Desktop [C] | 4 events. PermissionRequest 3600. Observes `request_user_input` from rollout files [C] | All events; rules file; v1 question = jump |
| Cursor | Observe-only, digest de-dup [C] | Answers `beforeShellExecution` [C] | Observe-only |
| Gemini | `BeforeTool` blocking (timeout 86400000 ms), `{"decision":"allow"}` [C]. Probably still double-prompts (§5.4). | Observe-only [C] | Observe-only |
| OpenCode | JS plugin v1+v2, `file://` ref [C] | JS plugin [C] | Drop-in `plugins/isla.js` |
| Status line | None | Wrapper with a delegate + re-entry guard [C] | Wrapper (§2.8) |

---

## 8. Terminal identification and focus

### 8.1 Capture in the helper

The hook has no controlling TTY (§1.2). Capture these.

**Env vars.** The whitelist already lives in `HookContext.environmentKeys`:

| Variable | Value / meaning | Notes |
|---|---|---|
| `TERM_PROGRAM` | `iTerm.app`, `Apple_Terminal`, `ghostty`, `WarpTerminal`, `WezTerm`, `vscode`, `tmux` (inside tmux), `zed`… | **Treat it as authoritative.** Per-app variables leak through GUI env inheritance (e.g. `open -a Warp` from a Ghostty tab), so check them only after it [C] (OVI `ClaudeHooks.swift`) |
| `__CFBundleIdentifier` | Bundle id of the GUI app that launched the shell | `com.googlecode.iterm2`, `com.apple.Terminal`, `com.mitchellh.ghostty`, `dev.warp.Warp-Stable`, `com.github.wez.wezterm`, `net.kovidgoyal.kitty`, `com.microsoft.VSCode`, `com.todesktop.230313mzl4w4u92` (Cursor; [U] after the rebrand) |
| `ITERM_SESSION_ID` | `w0t1p0:<UUID>` | The UUID after `:` equals the AppleScript `unique ID` of the session [C] |
| `TERM_SESSION_ID` | Terminal.app session UUID; iTerm sets it too | Not addressable via Terminal's AppleScript. Use **tty** instead [C]/[U] |
| `GHOSTTY_RESOURCES_DIR`, `GHOSTTY_BIN_DIR`, `GHOSTTY_SHELL_FEATURES` | Prove Ghostty only | **No per-surface id variable is documented** [V] <https://ghostty.org/docs/features/applescript> |
| `KITTY_WINDOW_ID`, `KITTY_PID`, `KITTY_LISTEN_ON` | Window id. `KITTY_LISTEN_ON` exists only if remote control is listening | |
| `WEZTERM_PANE`, `WEZTERM_UNIX_SOCKET` | Pane id | |
| `TMUX` (`/private/tmp/tmux-501/default,PID,IDX`), `TMUX_PANE` (`%12`) | Socket path is the first field of `TMUX` | |
| `ZELLIJ`, `ZELLIJ_SESSION_NAME`, `ZELLIJ_PANE_ID` | | |
| `VSCODE_PID`, `VSCODE_GIT_IPC_HANDLE`, `VSCODE_IPC_HOOK_CLI`, `CURSOR_TRACE_ID` | `CURSOR_TRACE_ID` marks Cursor's integrated terminal [C] (OVI) | |
| `WARP_IS_LOCAL_SHELL_SESSION` | Warp | |
| `CMUX_WORKSPACE_ID`, `CMUX_SURFACE_ID` | cmux [C] | Optional additions to the whitelist |

**TTY:** walk the ancestors for the first process with a controlling terminal (`ps -o tty= -p <pid>` → `ttys012` → `/dev/ttys012`).

**Inside tmux,** also record the outer client's tty: `tmux -S <sock> display-message -p -t "$TMUX_PANE" '#{client_tty}'` [C]. Run this from the helper, not later: the pane may move.

**Ghostty only:** on `SessionStart` and `UserPromptSubmit`, the app (not the helper) can record `id of focused terminal of selected tab of front window`, which is very likely the agent's terminal at that moment. OVI does this and clears it on later events [C]. Store the id per session.

### 8.2 Focus recipes

Run AppleScript out of process (`/usr/bin/osascript -e`) [C]. Each terminal needs an Automation permission prompt the first time.

**iTerm2** (by session UUID; fallback: `tty of aSession is "/dev/ttys012"`) [C]:

```applescript
tell application "iTerm2"
  activate
  repeat with w in windows
    repeat with t in tabs of w
      repeat with s in sessions of t
        if unique ID of s is "UUID-FROM-ITERM_SESSION_ID" then
          if miniaturized of w then set miniaturized of w to false
          select w
          select t
          select s
          return
        end if
      end repeat
    end repeat
  end repeat
end tell
```

**Terminal.app** (by tty) [C]:

```applescript
tell application "Terminal"
  activate
  repeat with w in windows
    try
      repeat with t in tabs of w
        if tty of t is "/dev/ttys012" then
          if miniaturized of w then set miniaturized of w to false
          set selected tab of w to t
          set index of w to 1
          return
        end if
      end repeat
    end try
  end repeat
end tell
```

The `try` matters: Terminal has an invisible tab-less window that throws -10000 [C].

**Ghostty ≥1.3.0** [V] <https://ghostty.org/docs/features/applescript>:

- Object model: `application → windows → tabs → terminals`. Terminals have `id`, `name` and `working directory`; **there is no `tty`**.
- Commands: `focus`, `activate window`, `select tab`.

```applescript
tell application "Ghostty"
  repeat with t in terminals
    if id of t is "SAVED-ID" then
      focus t
      activate
      return
    end if
  end repeat
  repeat with t in terminals
    if working directory of t is "/Users/u/proj" then
      focus t
      activate
      return
    end if
  end repeat
end tell
```

Prefer the saved id, then `working directory`, also trying the symlink-resolved path. If several terminals match, prefer one whose `name` (title) contains the agent name or the session-id prefix [C].

**WezTerm** [V] <https://wezterm.org/cli/cli/activate-pane.html>:

- `wezterm cli activate-pane --pane-id $WEZTERM_PANE`, then `open -b com.github.wez.wezterm`. The page doesn't say the CLI raises the window.
- Fallback: `wezterm cli list --format json`, match `tty_name` or `cwd`, then `activate-pane` or `activate-tab --tab-id` [C].

**Kitty** [V] <https://sw.kovidgoyal.net/kitty/remote-control/>:

- `kitten @ --to "$KITTY_LISTEN_ON" focus-window --match id:$KITTY_WINDOW_ID`, then `open -b net.kovidgoyal.kitty`.
- Needs `allow_remote_control` and `listen_on unix:/tmp/kitty-{kitty_pid}` in `kitty.conf`.
- Without a socket, `kitten @` works only from a process *inside* a kitty window, which Isla is not. Then all Isla can do is activate the app.
- Check that the socket is owned by the current user [C].

**tmux** [C]:

1. `tmux -S <sock> switch-client -c <client_tty> -t <session>`. Skip it when the client is already on that session: a redundant switch makes iTerm's `tmux -CC` rebuild its windows [C].
2. `tmux -S <sock> select-window -t "$TMUX_PANE"`
3. `tmux -S <sock> select-pane -t "$TMUX_PANE"`
4. Focus the outer terminal using the tmux **client** tty: Terminal/iTerm by tty, otherwise the Ghostty id or cwd.

**Warp:**

- There is no AppleScript or CLI to focus a tab [U].
- CodeIsland reads `~/Library/Group Containers/2BBY89MBSN.dev.warp/Library/Application Support/dev.warp.Warp-Stable/warp.sqlite` to map cwd to a tab, then posts ⌘1–⌘9 (Accessibility) [C].
- OVI walks "Switch to Next Tab" via the menu until the SQLite focused pane matches [C].
- **v1: `open -b dev.warp.Warp-Stable` only.**

**VS Code, Cursor/Grok Build, Windsurf, Zed:**

- No public API focuses a specific integrated-terminal tab [U].
- Raise the window that holds the workspace: `code -r <workspaceRoot>` / `cursor -r <root>` [C] (OVI).
- Or: System Events, then the window whose title contains the folder name, then `AXRaise` [C] (CodeIsland).
- For Cursor-IDE agent sessions, use `workspace_roots[0]` from the hook payload.

**Claude Desktop, Codex Desktop:** `codex://threads/<id>` for Codex.app [C] (OVI). Claude Desktop deep links are [U].

---

## 9. Mapping to Isla's `HookPhase` (existing `HookSignal.swift`)

The alias table already covers most names. To add:

- **Claude:** `PermissionDenied` (toolEnd/denied), `TaskCreated`/`TaskCompleted` (new `.task` phase, or `.toolEnd` with `action`), `PostCompact` (compact done).
- **Codex:** `Interrupt` → turnFailed/interrupted; `PostModelRequest` with `status:"failed"` → turnFailed.
- **Cursor:** `subagentStop`, `afterAgentResponse` → text; `sessionEnd`.
- **Gemini:** `AfterAgent` (already turnEnd); `Notification` with `ToolPermission` → `.permission`, display-only.
- **OpenCode:** `permission.asked` / `permission.replied`, `form.created` / `form.replied` / `form.cancelled`, `session.status`.

`HookReplies` currently answers only `("claude", .permission)`. Add:

- `("codex", .permission)` → allow or deny only. For `.allowAlways`, also write `isla.rules`; never send `updatedPermissions`.
- OpenCode → `{"decision":"once"|"always"|"reject"}`, which the plugin reads.
- Claude `ExitPlanMode` approve-with-mode → `updatedInput: request.input` + `setMode acceptEdits`.

---

## 10. Things to verify empirically before shipping (all [U] items)

1. **Claude, terminal vs. hook race.** Run a `PermissionRequest` hook that sleeps 60 s.
   - Does the terminal dialog render immediately?
   - When you answer in the terminal, is the hook process SIGTERM'd? Does its socket close?
   - Repeat for `AskUserQuestion` and `ExitPlanMode`.
2. **Codex, same test.** Is the TUI approval prompt hidden until the `PermissionRequest` hook returns? This decides whether the card needs an "answer in terminal" button that replies `{}` (§3.5).
3. **Codex hook environment and ancestry.** A probe hook dumps `env`, `ps -o pid,ppid,tty,command` of its ancestors, and `$$`. That shows whether `TERM_PROGRAM`/`TMUX_PANE` reflect the TUI's terminal when the shared daemon is in use.
4. **Codex trust persistence.** Install, trust, overwrite the helper binary at the same path, restart. Does it stay trusted (no re-review)?
5. **Login-shell pollution.** With a `.zprofile` that `echo`s, does Codex `PermissionRequest` allow still parse?
6. **Codex `request_user_input`.** Does `PreToolUse` fire with `tool_name: "request_user_input"`? Can an app-server client attached to the daemon socket receive `item/tool/requestUserInput` for a TUI-owned thread?
7. **Gemini on the installed version.** Does `BeforeTool` `{"decision":"allow"}` still leave the native confirmation (§5.4)?
8. **Grok Build.** Payload markers for Claude-imported hooks (`cursor_version`?) in both the Agents Window and the TUI. The new bundle id. Whether the `agent` CLI binary name changed.
9. **OpenCode 2.** The event object shape from `ctx.event.subscribe`, and the typed form-reply method.
10. **Claude `TodoWrite`.** Whether it still exists in some 2.1.335 sessions, and the shape of `tool_input.todos`.

---

## 11. Sources

**Claude Code:**

- <https://code.claude.com/docs/en/hooks>
- <https://code.claude.com/docs/en/hooks-guide>
- <https://code.claude.com/docs/en/statusline>
- <https://code.claude.com/docs/en/settings>
- <https://code.claude.com/docs/en/env-vars>
- <https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md>

**Codex:**

- <https://learn.chatgpt.com/docs/hooks> (redirect from <https://developers.openai.com/codex/hooks>)
- <https://learn.chatgpt.com/docs/config-file/config-advanced>
- <https://learn.chatgpt.com/docs/config-file/config-reference>
- <https://learn.chatgpt.com/docs/agent-configuration/rules>
- <https://github.com/openai/codex/tree/main/codex-rs/hooks> (`schema/generated/*`, `src/engine/command_runner.rs`)
- Local: `codex app-server generate-json-schema` (0.173.0) and `codex features list`

**Cursor / Grok Build:**

- <https://cursor.com/docs/agent/hooks> → <https://docs.grok.com/build/agents-window/hooks>
- <https://docs.grok.com/build/features/hooks>
- <https://docs.grok.com/build/agents-window/reference/third-party-hooks>
- Rename coverage:
  - <https://winbuzzer.com/2026/12/01/cursor-becomes-grok-build-with-a-rebuilt-ai-coding-workspace-xcxwbn/>
  - <https://testingcatalog.com/cursor-becomes-grok-build-with-a-rewritten-agents-window>
  - <https://thenewstack.io/spacex-cursor-grok-build/>
  - <https://www.webpronews.com/spacex-renames-cursor-to-grok-build/>

**Gemini CLI:**

- <https://geminicli.com/docs/hooks>
- <https://geminicli.com/docs/hooks/reference>
- <https://github.com/google-gemini/gemini-cli> (`packages/core/src/hooks/hookRunner.ts`, `scheduler/scheduler.ts`, `services/environmentSanitization.ts`, `docs/reference/configuration.md`)

**OpenCode:**

- <https://opencode.ai/docs/plugins>
- <https://opencode.ai/docs/build/plugins>
- <https://opencode.ai/docs/build/plugins/server>
- <https://opencode.ai/docs/build/plugins/migrate-v1>
- <https://github.com/anomalyco/opencode> (`packages/schema/src/permission.ts`, `form.ts`, `session-status-event.ts`)

**Terminals:**

- <https://ghostty.org/docs/features/applescript>
- <https://wezterm.org/cli/cli/activate-pane.html>
- <https://sw.kovidgoyal.net/kitty/remote-control/>

**Competitors** (read 2026-12-04):

- CodeIsland, MIT: <https://github.com/wxtsky/CodeIsland>. Files: `Sources/CodeIslandBridge/main.swift`, `CodeIslandCore/HookIntake.swift`, `Sources/CodeIsland/ConfigInstaller.swift`, `AppState+ToolUseCache.swift`, `AppState+CodexAppServer.swift`, `CodexPermissionRules.swift`, `TerminalActivator.swift`, `Resources/codeisland-opencode.js`, `.omg/rules/learned/*`, `CHANGELOG.md`.
- Open Vibe Island, GPL, read for understanding only: <https://github.com/Octane0411/open-vibe-island>. Files: `Sources/OpenIslandHooks/OpenIslandHooksCLI.swift`, `ClaudeHookInstaller.swift`, `ClaudeStatusLineInstallationManager.swift`, `CodexHookInstaller.swift`, `TerminalJumpService.swift`, `docs/hooks.md`.
