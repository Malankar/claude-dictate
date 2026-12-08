# Transcript box with a Copy button

## Why

When no text field has focus, a dictation can be lost. `paste()` asks
`Focus.surelyNoTextBox()`; many apps (Slack, VS Code, terminals, Electron apps)
do not report their focus, so the check is unsure and the app sends ⌘V anyway.
If nothing accepts the paste, the old clipboard is restored 0.8 s later and the
text is gone (only "Copy last transcript" in the menu still has it). The app
cannot tell whether a paste worked, so the safety net must appear every time.

## Goals

- After every dictation, show the transcript with a Copy button, like Wispr Flow.
- Never take keyboard focus from the app being typed into.

Non-goals: changing the clipboard restore, the focus check, or the other pills.

## Approaches considered

1. Box after every dictation (picked): nothing is ever lost; costs a brief box
   after successful pastes too.
2. Box only when the focus check is unsure or sure there is no text box: shows
   less often, but misses cases where the check wrongly reports a text box.
3. No box; keep the dictation on the clipboard: simplest, but overwrites the
   user's clipboard and gives no visible copy.

## Design

- Position: same place as the existing pill (Recording, Transcribing,
  Hands-free): centred horizontally, 90 pt above the bottom of the visible
  frame, on the screen with the mouse. Decided by the user.
- Look: the pill's dark rounded background, about 420 pt wide, a small status
  line ("Pasted", "No text box. Copied to clipboard", or the note such as a
  translation note), the transcript up to 3 lines with "…", a Copy button and
  a ✕ close button.
- Behaviour: stays 5 s. Hovering keeps it open; leaving closes it 2 s later.
  Copy puts the text on the clipboard, shows "Copied ✓", and closes it 1 s
  later. The next dictation's pill replaces it.
- Focus: the same non-activating panel; mouse events are on only while the box
  shows; buttons accept the first click so the app in front keeps focus.
- If a newer dictation has already started, the box is not shown (the
  recording pill stays).
- Clipboard: unchanged. A Copy click changes the pasteboard's change count, so
  the delayed restore does not overwrite it.

## Left to the builder

Exact spacing, fonts and colours, following the existing pill.
