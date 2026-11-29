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

Only the speech-to-text step runs. No agent runs and no tokens are used.

## Requirements

- macOS 13 or later.
- [Claude Code](https://claude.com/claude-code) installed.
- Claude Code signed in with a Claude subscription (`claude auth login`).
  Voice dictation does not work with API-key sign-in.
- Voice dictation not disabled by your organisation.

ClaudeDictate checks the first three at launch and tells you what is missing.

## Install

1. Download `ClaudeDictate-<version>.dmg` from the
   [Releases page](https://github.com/Malankar/claude-dictate/releases), open
   it, and drag ClaudeDictate onto the Applications folder next to it. Then
   eject the disk image.
2. Open it. The app is not notarised, so macOS blocks the first launch. Open
   System Settings → Privacy & Security and choose "Open Anyway".
3. Allow the microphone when asked.
4. Allow ClaudeDictate under System Settings → Privacy & Security →
   Accessibility. It needs this to see the Fn key and to paste for you.
5. On the first run, Claude Code asks whether to trust the folder it runs in.
   ClaudeDictate uses its own empty folder and shows an "Approve" dialog for it.

When the menu-bar line reads "Ready: hold Fn to dictate", it is set up.

## Use

1. Click into any text box.
2. Hold Fn. Wait for the red "Recording…" pill, then speak.
3. Release Fn. The text appears at your cursor about a second later.

The menu-bar icon shows the state, the last result, "Copy last transcript",
"Restart Claude session" and "Start at login".

## Good to know

- Combinations such as Fn+Arrow do not start a dictation. Fn must be held on
  its own for 0.2 seconds.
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
- The app sees key presses only to notice Fn. It does not record or store them.
- It depends on Claude Code's keys and screen text, so a Claude Code update can
  break it.
- This uses Claude Code in a way Anthropic does not document. Check the terms
  that apply to your Claude plan before relying on it or sharing it widely.

## Troubleshooting

- Menu shows "Allow ClaudeDictate under Accessibility…": grant the permission,
  then quit and reopen the app if the line does not change.
- "Last: no speech captured": look at
  `~/Library/Application Support/ClaudeDictate/helper.log`.
- After every rebuild the app's signature changes, so macOS asks for the
  Accessibility permission again.

## Build

Needs the Xcode Command Line Tools.

```
./build.sh
```

This produces `build/ClaudeDictate.app` (Apple silicon and Intel) and
`dist/ClaudeDictate-<version>.dmg`.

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

## License

MIT. See [LICENSE](LICENSE).
