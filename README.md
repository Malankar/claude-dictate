<img src="icon/AppIcon-1024.png" width="128" alt="ClaudeDictate icon">

# ClaudeDictate

A small macOS menu-bar helper for push-to-talk dictation. Hold **Fn**, speak,
release, and the text is pasted wherever your cursor is.

It is a hobby project. It is not made by, or affiliated with, Anthropic.

## How it works

ClaudeDictate does not transcribe anything itself. It uses the voice dictation
that is built into Claude Code.

1. At launch it starts the normal `claude` program in a hidden pseudo-terminal,
   with voice dictation in tap mode.
2. When you hold Fn, it presses `Space` in that hidden session, which starts
   Claude Code's recording. A pill on screen shows "Recording…".
3. When you release Fn, it presses `Space` again. Claude Code finalises the
   transcript and submits it as a prompt.
4. A `UserPromptSubmit` hook saves the prompt text to a file and exits with
   code 2. That blocks the prompt, so it is never sent to a model.
5. ClaudeDictate reads the file and pastes the text at your cursor.

While you speak, Claude Code draws the words it hears into its hidden input
box. ClaudeDictate rebuilds that hidden screen from the terminal output and
types each new word at your cursor, letter by letter, so step 5 only has to
add or fix what is still missing.

Only the speech-to-text step runs. No agent runs and no tokens are used.

## Requirements

- macOS 13 or later.
- [Claude Code](https://claude.com/claude-code) installed.
- Claude Code signed in with a Claude subscription (`claude auth login`).
  Voice dictation does not work with API-key sign-in.
- Voice dictation not disabled by your organisation.

ClaudeDictate checks the first three at launch and tells you what is missing.

## Install

1. [**Download ClaudeDictate.dmg**](https://github.com/Malankar/claude-dictate/releases/latest/download/ClaudeDictate.dmg),
   open it, and drag ClaudeDictate into Applications.
2. The app is not signed with an Apple Developer certificate, so run this once
   in Terminal before opening it:

   ```sh
   xattr -d com.apple.quarantine /Applications/ClaudeDictate.app
   ```

3. Open ClaudeDictate, then allow the microphone and Accessibility.

See [docs/INSTALL.md](docs/INSTALL.md) for the no-Terminal way, upgrading and
uninstalling.

## Use

1. Click into any text box.
2. Hold Fn. Wait for the red "Recording…" pill, then speak. The words are
   typed at your cursor as you speak.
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

The menu-bar icon shows the state, the last result, "Dictation key",
"Hands-free key", "Microphone", "Translate to English", "Copy last transcript",
"Start at login", the app version, "Check for Updates…" and "Send Feedback…".
If the hidden Claude session fails to start, a "Try Again" item appears under
the status line.

"Send Feedback…" opens a short Google Form in your browser for bug reports and
ideas. The app and macOS versions are filled in for you; nothing else is sent.

To change keys, open "Dictation key" and choose Fn, Right ⌥ or Right ⌘. That key
is held to talk and double-tapped for hands-free. "Hands-free key" is optional
(off by default): one tap of that key starts hands-free mode, the next tap
stops it. Each is a modifier key pressed on its own, so it never types anything
into your app.

Updates: at launch and once a day the app asks GitHub for the newest release.
When there is a newer one, it downloads `ClaudeDictate.dmg` in the background,
copies the app out of it, and checks that it is ClaudeDictate, the expected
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
Tamil, Telugu and so on), the app asks Claude Haiku, through a one-off
`claude -p` call on your subscription, to translate it, then pastes the English.
This adds about 2 to 3 seconds and shows "Translating…". Dictation that is
already in English letters is pasted at once, unchanged. If the translation
fails or takes more than 20 seconds, the original text is pasted.

To get a polished version of what you said, tap Shift once while recording,
either while holding Fn or in hands-free mode. The pill shows "· Rephrase", and
a second tap turns it off again. When the recording stops, the app asks Claude
Haiku (one `claude -p` call) to fix the grammar, drop filler words and make the
text clear and professional, then pastes the result. For example, "so um I
think we should like ship it friday" pastes "I think we should ship it on
Friday." This adds about 2 to 3 seconds and shows "Rephrasing…". A request
stays a request: "write an email to Raj…" is rephrased, not answered. With
"Translate to English" on, dictation in another language is translated and
polished in the same call. Shift pressed with another key (typing a capital
letter) does not count. Dictation without the tap is not affected. If the call
fails, your words are pasted as they are.

To pick the microphone, open "Microphone" in the menu and choose one. Claude
Code has no microphone setting of its own and records from your Mac's default
input. So this changes that default, the same as System Settings → Sound →
Input. The hidden Claude session restarts for a few seconds to pick up the new
microphone.

## Good to know

- Combinations such as Fn+Arrow or ⌘+C do not start a dictation. The key must
  be held on its own for 0.2 seconds.
- A recording shorter than 0.7 seconds counts as an accidental tap. It is
  thrown away, and the app is ready again in about a second.
- Phrases under three words take about 3 seconds longer, because Claude Code
  only auto-submits three words or more.
- A recording stops by itself after 60 seconds of silence or 10 minutes.
- Your audio goes to Anthropic through your own Claude Code sign-in, exactly as
  it does when you dictate inside Claude Code.
- ClaudeDictate does not log transcripts, but Claude Code keeps submitted
  prompts in its local prompt history.
- The hidden session loads none of your Claude Code plugins, hooks or MCP
  servers (`--setting-sources project --strict-mcp-config`), and it has no
  tools (`--tools ""`). Even if a prompt got past the hook, Claude could only
  reply with text; it could not read files or run commands.
- The transcript is marked as transient on the clipboard, so clipboard
  managers that respect that marker do not keep it.
- The app sees key presses only to notice the dictation keys. It does not
  record or store them.
- It depends on Claude Code's keys and screen text, so a Claude Code update can
  break it.
- This uses Claude Code in a way Anthropic does not document. Check the terms
  that apply to your Claude plan before relying on it or sharing it widely.

## Troubleshooting

- Menu shows "Allow ClaudeDictate under Accessibility…": grant the permission,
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

This produces `build/ClaudeDictate.app` (Apple silicon and Intel) and
`dist/ClaudeDictate.dmg`.

The icon is drawn by `icon/make_icon.swift`. To change it, edit that file and
regenerate `icon/AppIcon.icns`:

```
swiftc -O icon/make_icon.swift -framework AppKit -o build/make_icon
build/make_icon icon        # red app icon (add "blue" for the alternative)
```

Self-test, which types text in place of speech and keeps the microphone off:

```
./build/ClaudeDictate.app/Contents/MacOS/ClaudeDictate --selftest
```

`--logic-check` runs the checks that need neither Claude Code nor a
microphone. `--fix-check` types a sample text into the text box you click
into and fixes two parts inside it, to show whether that app takes the arrow
keys as plain cursor moves.

## License

MIT. See [LICENSE](LICENSE).
