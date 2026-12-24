<img src="icon/AppIcon-1024.png" width="128" alt="VoiceHitch icon">

# VoiceHitch

A small macOS menu-bar helper for push-to-talk dictation. Hold **Fn**, speak,
release, and the text is pasted wherever your cursor is.

It has no speech model of its own. It hitches a ride on the voice dictation of
an AI tool you already have. You choose the provider in the menu:

| Provider | Tool it uses | Sign-in |
|---|---|---|
| Claude | [Claude Code](https://claude.com/claude-code) (`claude`) | Claude subscription |
| Gemini | [Antigravity CLI](https://antigravity.google/docs/cli/install) (`agy`) | Google account |

It is a hobby project. It is not made by, or affiliated with, Anthropic or
Google. Up to version 0.9.2 it was called ClaudeDictate.

## How it works

At launch VoiceHitch starts the provider's normal command-line program in a
hidden pseudo-terminal. When you hold Fn, it presses the key that starts that
program's voice dictation, and presses it again when you release Fn.

- **Claude:** the key is `Space`, with voice dictation in tap mode. Claude Code
  finalises the transcript and submits it as a prompt. A `UserPromptSubmit`
  hook saves the prompt text to a file and exits with code 2. That blocks the
  prompt, so it is never sent to a model.
- **Gemini:** the key is `F5`. The Antigravity CLI leaves the transcript in its
  prompt box and submits nothing. VoiceHitch then presses `Ctrl+G`, which opens
  the prompt in `$EDITOR`. That "editor" is a small script that saves the text
  to a file and empties the box.

VoiceHitch reads the file and pastes the text at your cursor.

While you speak, the tool draws the words it hears into its hidden input box.
VoiceHitch rebuilds that hidden screen from the terminal output and types each
new word at your cursor, letter by letter, so the last step only has to add or
fix what is still missing.

Only the speech-to-text step runs. No agent runs and no prompt is sent to a
model. Google may still limit how much you can dictate on your plan.

### Why there is no Codex

Codex CLI has no dictation, and OpenAI has
[no plans to add it](https://github.com/openai/codex/issues/46698). Its `/voice`
is a spoken conversation in which the model answers back, not a transcript.

## Requirements

- macOS 13 or later.
- One of these, installed and signed in:
  - Claude Code with a Claude subscription (`claude auth login`). Voice
    dictation does not work with API-key sign-in, and your organisation must
    not have disabled it.
  - Antigravity CLI with a Google account (`agy login`). Google supports
    dictation on personal accounts and on some Gemini Enterprise plans, not on
    Gemini Team or Workspace pay-as-you-go plans.

VoiceHitch checks this at launch and tells you what is missing.

## Install

1. [**Download VoiceHitch.dmg**](https://github.com/Malankar/claude-dictate/releases/latest/download/VoiceHitch.dmg),
   open it, and drag VoiceHitch into Applications.
2. The app is not signed with an Apple Developer certificate, so run this once
   in Terminal before opening it:

   ```sh
   xattr -d com.apple.quarantine /Applications/VoiceHitch.app
   ```

3. Open VoiceHitch, then allow the microphone and Accessibility.

See [docs/INSTALL.md](docs/INSTALL.md) for the no-Terminal way, upgrading and
uninstalling.

## Use

1. Click into any text box.
2. Hold Fn. Wait for the red "Recording…" pill, then speak. The words are
   typed at your cursor as you speak. With Gemini the pill first says
   "Connecting…" for about half a second; words spoken then are not heard.
3. Release Fn. About a second later the text is complete.

"Type as you speak" in the menu turns the live typing off; the text is then
pasted in one go when you release Fn. Some things to know about live typing:

- Words are typed live only when macOS says for sure that a text box has
  focus (or the app is a terminal). When it cannot tell, the text is pasted
  when you release Fn, as before.
- The words are typed as key presses, so the app you type in may change them
  the way it changes your own typing (smart quotes, autocorrect).
- If you press a key or click while speaking, the typing stops, and a box
  shows the full text at the end if anything is still missing.
- The words typed while you speak are a first guess. When the final text
  differs somewhere inside them (a word was dropped or changed), only that
  part is deleted and typed again: the cursor runs there with the arrow keys
  and comes back to the end. Wait until it is back before you type or click.
- With Right ⌘ as the dictation key, the words appear when you release the
  key, because a letter typed while ⌘ is down could be taken as a shortcut.
  In hands-free mode they appear as you speak. Fn and Right ⌥ type as you
  speak in both modes.
- If you switch to another app while speaking, the typing stops. The words
  typed so far stay where they are, and a box shows the full text with a Copy
  button.
- Text in other scripts (Devanagari, Tamil, …) is not typed live. It is pasted
  at the end, as is a translation or a rephrasing, which replaces the live
  words.
- After about 2,500 characters in one dictation the live typing stops and the
  rest is pasted at the end.

For long dictations, use hands-free mode: double-tap Fn, speak as long as you
like, then tap Fn once to stop. Hands-free recordings stop by themselves after
5 minutes; the pill counts down the last 30 seconds.

When a text box has focus, the text is pasted and nothing else appears. If the
app does not tell macOS what has focus (some terminals and other apps), the
text is pasted too.

Chrome (and Brave, Edge, Arc) and Electron apps (Slack, VS Code) report focus
only to screen readers. So the app asks them to turn that on when they come to
the front: `AXEnhancedUserInterface` for Chromium browsers and
`AXManualAccessibility` for Electron apps. This is what lets a Chrome page with
no text box focused show the box. Window managers such as Rectangle can move
Chrome windows less smoothly while it is on.

If no text box has focus for sure (for example Finder is in front), the text is
not pasted. It stays on the clipboard instead, and a box in the same place as
the pill shows the text with a Copy button and says "No text box. Copied, press
⌘V to paste". The box also shows when translating or rephrasing failed. It
closes after 5 seconds, or 2 seconds after you move the mouse off it. If a
paste ever lands nowhere, "Copy last transcript" in the menu still has the text.

The menu-bar icon shows the state, the last result, "Provider", "Dictation key",
"Hands-free key", "Microphone", "Translate to English", "Copy last transcript",
"Start at login", the app version, "Check for Updates…" and "Send Feedback…".
If the hidden session fails to start, a "Try Again" item appears under
the status line.

"Send Feedback…" opens a short Google Form in your browser for bug reports and
ideas. The app and macOS versions are filled in for you; nothing else is sent.

To change keys, open "Dictation key" and choose Fn, Right ⌥ or Right ⌘. That key
is held to talk and double-tapped for hands-free. "Hands-free key" is optional
(off by default): one tap of that key starts hands-free mode, the next tap
stops it. Each is a modifier key pressed on its own, so it never types anything
into your app.

Updates: at launch and once a day the app asks GitHub for the newest release.
When there is a newer one, it downloads `VoiceHitch.dmg` in the background,
copies the app out of it, and checks that it is VoiceHitch, the expected
version, and correctly signed. The menu then shows "Restart to Update". Choosing
it quits the app, swaps in the new version, and opens it again. Nothing is
installed until you choose it. "Check for Updates…" runs the same check on
demand.

Releases from 0.5.0 on are signed with the same self-signed certificate. So
macOS keeps the microphone and Accessibility permissions across updates, and the
app installs an update only if it is signed with that same certificate. Moving
from 0.4.0 or older to 0.5.0 asks for both permissions once more. If the app
runs from the disk image or from a folder you cannot write to, it opens the
release page instead.

"Translate to English" (off by default) lets you speak another language and get
English text. When dictation comes back in a non-Latin script (Hindi, Marathi,
Tamil, Telugu and so on), the app asks a model to translate it, in a one-off
call on your subscription, then pastes the English. With Claude that is Haiku
through `claude -p` and adds about 2 to 3 seconds; with Gemini it goes through
`agy` and adds about 10 seconds. The pill shows "Translating…" meanwhile. Dictation that is
already in English letters is pasted at once, unchanged. If the translation
fails or takes more than 20 seconds (30 with Gemini), the original text is
pasted.

To get a polished version of what you said, tap Shift once while recording,
either while holding Fn or in hands-free mode. The pill shows "· Rephrase", and
a second tap turns it off again. When the recording stops, the app asks the same
model (one call) to fix the grammar, drop filler words and make the text clear
and professional, then pastes the result. For example, "so um I
think we should like ship it friday" pastes "I think we should ship it on
Friday." This takes as long as a translation and shows "Rephrasing…". A request
stays a request: "write an email to Raj…" is rephrased, not answered. With
"Translate to English" on, dictation in another language is translated and
polished in the same call. Shift pressed with another key (typing a capital
letter) does not count. Dictation without the tap is not affected. If the call
fails, your words are pasted as they are.

To pick the microphone, open "Microphone" in the menu and choose one. The tools
record from your Mac's default input. So this changes that default, the same as
System Settings → Sound → Input. The hidden session restarts for a few seconds to pick up the new
microphone.

## Good to know

- Combinations such as Fn+Arrow or ⌘+C do not start a dictation. The key must
  be held on its own for 0.2 seconds.
- A recording shorter than 0.7 seconds counts as an accidental tap. It is
  thrown away, and the app is ready again in about a second.
- With Claude, phrases under three words take about 3 seconds longer, because
  Claude Code only auto-submits three words or more. A recording stops by itself
  after 60 seconds of silence or 10 minutes.
- Your audio goes to the provider you chose, Anthropic or Google, through your
  own sign-in, exactly as it does when you dictate inside its tool.
- VoiceHitch does not log transcripts, but Claude Code keeps submitted
  prompts in its local prompt history.
- The hidden Claude session loads none of your Claude Code plugins, hooks or MCP
  servers (`--setting-sources project --strict-mcp-config`), and it has no
  tools (`--tools ""`). Even if a prompt got past the hook, Claude could only
  reply with text; it could not read files or run commands.
- The Antigravity CLI has no switch for leaving out your plugins, hooks and MCP
  servers, so the hidden Gemini session loads them. VoiceHitch never submits a
  prompt there, and it starts the session with every kind of tool denied.
- The transcript is marked as transient on the clipboard, so clipboard
  managers that respect that marker do not keep it.
- The app sees key presses only to notice the dictation keys. It does not
  record or store them.
- It depends on the keys and screen text of Claude Code and the Antigravity CLI,
  so an update of either can break it.
- This uses both tools in a way their makers do not document. Check the terms
  that apply to your plan ([Antigravity](https://antigravity.google/terms/))
  before relying on it or sharing it widely.
- The data folder and the app's internal identifier still carry the old name,
  so macOS keeps the permissions of earlier versions.

## Troubleshooting

- Menu shows "Allow VoiceHitch under Accessibility…": grant the permission,
  then quit and reopen the app if the line does not change.
- "Last: no speech captured": look at
  `~/Library/Application Support/ClaudeDictate/helper.log`.
- A build from source has an ad-hoc signature, because the signing
  certificate is not in the repository. Its signature changes on every
  rebuild, so macOS asks for the Accessibility permission again. It does not
  update itself, because it cannot check a release's certificate; "Check for
  Updates…" opens the release page instead.

## Build

Needs the Xcode Command Line Tools.

```
./build.sh
```

This produces `build/VoiceHitch.app` (Apple silicon and Intel) and
`dist/VoiceHitch.dmg`. It also makes `dist/ClaudeDictate.dmg`, the same app under
its old name. Versions up to 0.9.2 only update from that file, so attach both to
a release.

The icon is drawn by `icon/make_icon.swift`. To change it, edit that file and
regenerate `icon/AppIcon.icns`:

```
swiftc -O icon/make_icon.swift -framework AppKit -o build/make_icon
build/make_icon icon        # red app icon (add "blue" for the alternative)
```

Self-test, which types text in place of speech and keeps the microphone off:

```
./build/VoiceHitch.app/Contents/MacOS/VoiceHitch --selftest            # Claude
./build/VoiceHitch.app/Contents/MacOS/VoiceHitch --selftest --gemini
```

`--logic-check` runs the checks that need neither an AI tool nor a
microphone. `--fix-check` types a sample text into the text box you click
into and fixes two parts inside it, to show whether that app takes the arrow
keys as plain cursor moves.

## License

MIT. See [LICENSE](LICENSE).
