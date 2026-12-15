# Type as you speak

## Why

Today the words appear only after the key is released. While speaking, the
user sees just the "Recording…" pill, so they cannot tell whether they are
being heard correctly until the end. Claude Code's own terminal shows the words
live in its prompt while you speak. The user wants the same, but typed straight
into the text box that has focus in the app in front (Slack, a browser, a
terminal), not in the pill.

## Goals

- While recording, each word is typed at the cursor of the focused text box
  within about a quarter of a second of Claude Code showing it.
- When the recording ends, the text in the text box equals what is pasted
  today (the transcript, or its translation or rephrasing).
- Works in hold-to-talk and in hands-free mode, with every dictation key.

Non-goals: live text in the pill; a macOS input method with underlined
"marked" text; any change to how the final transcript is captured (the
`UserPromptSubmit` hook stays the source of truth).

Anti-goals, which make the feature a failure even if it "works":

- A dictation is lost, or ends up half typed with no way to get the rest.
- The app deletes text the user did not dictate in this dictation.
- Typed letters fire shortcuts because no text box had focus.
- The typed letters cancel or disturb the dictation itself.

## What the spike showed (Claude Code 2.1.347)

A throwaway script ran `claude` in a pseudo-terminal with the app's own
settings and saved every byte while the user spoke 18 words.

- Live words are drawn into the input box in grey, one word per write, at the
  cursor. A level-meter glyph (one of `▁▂▃▄▅▆▇█`) always follows the last word
  while recording.
- All 18 updates only added text. Nothing already shown was ever changed.
- The live text at the end was identical to the prompt the hook captured.
- Words are drawn with relative cursor moves (`ESC[nC`, `ESC[nA`, `\r`, …), so
  the bytes are not readable as plain text. A small screen model that applies
  the cursor moves rebuilt the input box correctly at every step.
- The input box sits between the last two rows that start with `─`. Its first
  line starts with `❯` and a no-break space; wrapped lines are indented two
  columns. Lines wrap at word boundaries (the space is dropped), and a word
  longer than the line is cut at the full width of 106 text columns.

One short sample cannot prove that Claude Code never rewrites earlier words,
so the design still handles rewrites, within a limit.

## Approaches considered

1. Type as you speak with key events, and fix by backspacing (picked by the
   user). Works wherever pasting works today, leaves the clipboard alone, and
   feels like Claude Code. Cost: a fix means deleting in someone else's app,
   so it needs strict limits.
2. Type only words that have stopped changing. Never deletes while speaking,
   but words come about a second late. The spike showed words do not change
   in practice, so the delay buys nothing.
3. Write through the Accessibility API. Dropped: Slack, VS Code and terminals
   do not support it reliably.
4. A real input method with marked text. Dropped: the user would have to
   install it and switch keyboard source for every dictation.

## Design

### Reading the live text (`ClaudeSession`)

- A small terminal screen model (30 rows × 110 columns, the size of the
  pseudo-terminal) is fed every chunk in `drain()`. It handles printable
  characters, `\r`, `\n`, backspace, cursor up/down/forward/back, cursor
  column, cursor position, erase-in-line and erase-in-display. Colours, titles
  and anything else are skipped. The existing `screen` byte buffer and
  `screenText()` stay as they are for the startup checks.
- While `state == .recording`, after each chunk the input box is read. It
  counts as live text only if it ends with a level-meter glyph. That glyph is
  removed, the prompt mark and indents are removed, and the lines are joined
  with one space. (Only a single word longer than a whole line, 106 columns,
  is cut without a space. Speech does not produce one; if it ever happens the
  text stops matching, the typer freezes, and the end step puts it right.)
- A new callback `onLiveText: ((String) -> Void)?` fires on the main queue
  when the live text changes. It is not logged (transcripts are never logged).

### Typing it (new `LiveTyper`)

- Keeps `typed`, the exact text it has typed in this dictation.
- New live text that starts with `typed`: type the rest.
- New live text that differs: allowed to fix only if all of these hold: at
  most 40 characters must be deleted, the app in front is the one typing
  started in, and no dictation key is physically held (a held Fn could turn
  Backspace into forward delete). Otherwise it **freezes**: it types nothing
  more in this dictation and leaves the rest to the end step.
- It also freezes when: `Focus.surelyNoTextBox()` is true, the app in front
  changes, Shift toggled rephrase on, or the live text has letters outside
  the Latin ranges (`Translator.needsTranslation`). Other scripts are never
  typed live, whatever the translate setting: the screen model counts one
  cell per character, and one Backspace does not always delete one character
  there. (Changed while building; the first draft tied this to the setting.)
- It does not start at all when the setting is off, when Accessibility is not
  granted (`AXIsProcessTrusted()`), or while an earlier dictation is still
  being translated or rephrased. Then the dictation works as today. The last
  rule means a late result can only ever delete its own live text, never a
  newer dictation's.
- A cancelled recording leaves any words it typed. (Changed in review: a
  recording is cancelled when it is shorter than 0.7 s, before any word can
  arrive, or when another key was pressed, and after that key the cursor may
  have moved, so deleting is not safe.)
- The first word is typed only when a text box has focus **for sure**: the
  focused element is editable or has a text role, or the app is a known
  terminal. When macOS cannot tell, nothing is typed live and the text is
  pasted at the end, as today. (Changed in review: a paste on a list or a
  web page does nothing, but typed letters can fire the app's shortcuts.)
- A real key press or mouse click after the first typed word freezes the
  typer as "focus lost": the cursor may be anywhere, so the typed words are
  never touched again.
- While Right ⌘ is physically held, nothing is typed; the text arrives on
  release. A letter that an app takes together with ⌘ is a shortcut, and it
  is not proven that every app goes by the cleared flags of the key event.
  With Fn or Right ⌥ held, words are typed. (0.9.0 also waited with Right ⌥,
  which left people with that key without the feature; with ⌥ the worst case
  is a wrong character.)
- Nothing is typed live when the keyboard input source is not ASCII-capable
  (an input method such as Japanese or Pinyin would swallow the keys).
- Typing uses `CGEvent` key events carrying the text
  (`keyboardSetUnicodeString`), in pieces of at most 20 UTF-16 units, with the
  event flags cleared so that a held Fn, Right ⌥ or Right ⌘ does not turn
  letters into shortcuts. Backspace is `kVK_Delete`, also with cleared flags.
- Every event the app posts is tagged (`eventSourceUserData`). The global
  `keyDown` monitor in `installKeyMonitors()` must ignore tagged events;
  otherwise `otherKeyUsed()` would treat the app's own typing as a shortcut.

### Pace (added after the first hands-on test)

Claude Code shows a whole word at a time. Typed as it comes, the text jumps a
word at a time and feels robotic. So `LiveTyper` queues the letters and types
them one by one:

- The first letter of a waiting word is typed at once.
- The wait before each next letter is `0.18 s / letters waiting`, kept
  between 0.006 s and 0.028 s, times a random factor from 0.75 to 1.25. A
  single word flows in at a quick typist's pace; a backlog is cleared in
  about 0.18 s, so the text never falls behind the voice.
- A change to letters that are still waiting costs no Backspace.
- The app in front is checked before every letter.
- At the end, a rest of up to 80 Latin characters is typed out the same way
  instead of pasted, so the last words do not pop in. If the user presses a
  key or clicks during that, the remainder is typed at once, as a paste
  would have been. A longer rest is pasted.

### When the recording ends (`deliver` and `paste`)

`T` is what was typed live, `F` the text that would be pasted today.

- `F == T` always ends the dictation with nothing more to do.
- Otherwise, if the typer froze as "focus lost" (the app in front changed, no
  text box had focus, or the user typed or clicked), nothing more is typed,
  pasted or deleted anywhere. `T` stays where
  it is, and the transcript box shows all of `F` with a Copy button and the
  status "Focus changed. Copy the full text here". (My call: half a sentence
  in Slack and the other half in Chrome is worse than one clear box.)
- `F` starts with `T`: the rest goes through the existing `paste()` path
  (clipboard, ⌘V, clipboard restore). After a fix that deleted characters,
  the clipboard is restored later, by 0.01 s per deleted character, so a
  slow app has pasted before its old clipboard comes back.
- `F` differs from `T`: backspace to the common start and paste the rest.
  There is no 40-character limit here. (Only Latin text is ever typed live,
  so the only reason a fix is not allowed is lost focus, the first rule.)
- If a newer dictation has started by the time a translation or rephrasing
  arrives, nothing is deleted and the whole result is pasted, as today.
- Translate or rephrase: the live text stays visible while the call runs.
  When the result arrives it replaces `T` by the same rule. If the call
  fails, the plain transcript is used and today's failure note is shown.
- No transcript captured but `T` is not empty: keep `T` as the result.
- `lastTranscript` and "Copy last transcript" always hold the final text.

### Setting

A menu item "Type as you speak", stored in UserDefaults, on by default. Off
gives exactly today's behaviour.

### Unchanged

The pill texts, the hook, cancelling short recordings, the self-stop after
silence, the clipboard handling inside `paste()`, and the transcript box in
its current cases.

## Known costs, accepted

- Each burst of typed words is its own undo step in the app in front.
- Typed keys, unlike a paste, pass through the app's own typing helpers:
  smart quotes, autocorrect, auto-capitalising, Slack's emoji and markdown
  shortcuts, a browser address bar's autocomplete. The text in the box can
  then differ a little from the transcript (for example `don’t` for `don't`).
  These mostly keep the character count, so a later fix still deletes the
  right amount. Turning the setting off avoids all of it.
- If the user clicks into another text box of the same app, or types by hand,
  during a dictation, the app cannot see it. An end fix could then delete the
  wrong characters. The spike suggests a fix is rare (live text matched the
  final text), and the 40-character limit bounds it while speaking.
- Very long dictations outgrow the visible input box (measured: after about
  24 lines, roughly 2,500 characters). The box can then no longer be read,
  live typing stops, and the end step pastes the rest.

## Left to the builder

- Names, file layout inside `main.swift`, exact timing between key events.
- How to test: at least the screen model and the line joining should be
  checked without a microphone (for example in `--self-test`, by typing a
  long phrase and comparing the box text with the phrase). Captured speech
  must not be committed.
- Whether to verify the cleared-flags typing first: with Right ⌘ held, typed
  letters must arrive as plain letters in a native app, a Chromium browser, an
  Electron app and a terminal. If any app ignores the cleared flags, live
  typing must pause while that key is held and catch up on release.
- README: update "How it works" and "Use".
