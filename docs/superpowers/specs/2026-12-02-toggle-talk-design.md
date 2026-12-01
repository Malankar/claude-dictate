# Toggle talk, key choice, quick-tap fix and copy fallback

Date: 2026-12-02. Status: approved and built (0.6.0).

## Why

Holding Fn gets tiring for long dictations. The user wants a hands-free
(toggle) mode and a choice of keys. Two existing problems block a good
toggle mode: a quick tap locks the app for about 8 seconds, and a
transcript is lost when no text box has focus.

## Goals

1. **Hands-free mode.** Double-tap the dictation key (two presses within
   0.5 s) to start recording. Tap the key once more to stop. Holding the key
   still works as push-to-talk, as today.
2. **Key choice.** A menu "Dictation key" with Fn (default), Right Option and
   Right Command. An optional menu "Hands-free key" with Off (default),
   Fn, Right Option and Right Command; a single tap of that key starts and
   stops hands-free mode. The key used for dictation is greyed out in the
   hands-free menu, and the reverse. Choices are saved in `UserDefaults`.
3. **Quick-tap fix.** A recording shorter than 0.7 s is treated as an
   accident: stop it, clear the prompt, show "Too short" briefly, and be
   ready again in about 1 s instead of 8.
4. **Long dictations.** The wait for the transcript grows with recording
   length (8 s, plus 1 s per 10 s recorded, capped at 60 s). Hands-free
   recordings stop on their own after 5 minutes; the pill shows the time
   left during the last 30 s.
5. **Copy fallback.** Before pasting, ask macOS for the focused element
   (`kAXFocusedUIElementAttribute`). If nothing editable has focus, put the
   text on the clipboard, keep it there (do not restore the old clipboard,
   do not mark it transient), and show "No text box. Copied, press ⌘V" for
   about 4 s. If the check cannot tell, paste as today.

## Non-goals

- Any-key shortcut recorder or key blocking (rejected: needs a stronger
  event tap, conflicts with other apps).
- Live transcript preview.
- A settings window. Everything stays in the menu-bar menu.

## Anti-goals

- A stray single tap must never start a long recording.
- A late transcript from a cancelled recording must never be pasted into
  a later dictation.
- The app must never skip pasting into a real text box because the focus
  check was unsure.

## Approaches considered

1. **Preset modifier keys, double-tap for hands-free (chosen).** Modifier
   keys pressed alone type nothing, so the existing `flagsChanged` monitor
   is enough. Double-tap matches Wispr Flow and is hard to do by accident.
2. **Record any shortcut.** Most flexible, but needs a `CGEventTap` to
   swallow keys and can clash with other apps. About twice the work.
3. **Single tap starts hands-free (Superwhisper style).** No setup, but a
   stray tap of Fn would start a 5-minute recording.

## How it fits the current code (`main.swift`)

- `hotKeyLabel` and `flagsChanged` become driven by the chosen key
  (`kVK_Function`, `kVK_RightOption`, `kVK_RightCommand` and their
  modifier flags). The 0.2 s `fnHoldDelay` and the "other key pressed means
  shortcut" cancel stay.
- A small key-gesture state machine decides hold vs. double-tap vs.
  short tap, and calls the existing `beginRecording()` / `endRecording()`.
- `ClaudeSession` gets a cancel path for short recordings and a dictation
  id, so `awaitTranscript` ignores transcripts that belong to a cancelled
  dictation.
- `deliver(_:)` gains the focus check and the keep-on-clipboard branch.
- The pill text follows the mode: "Recording… release Fn to stop" or
  "Hands-free: tap Fn to stop".

## Calls I made (check these)

- No Copy button in the no-text-box popup. The text is already on the
  clipboard, and "Copy last transcript" in the menu covers a clipboard that
  was overwritten since. The pill is not clickable today, so a button would
  need a new interactive panel.
- Numbers: 0.5 s double-tap window, 0.7 s minimum recording, 5 min
  hands-free limit, transcript wait 8–60 s.
- If Claude Code prints a "no speech" message, end the wait as soon as it
  appears. To be checked during the build; skipped if no such message.

## Left to the builder

- Exact modifier-flag checks for the right-hand keys (device-dependent
  flags `NX_DEVICERALTKEYMASK` / `NX_DEVICERCMDKEYMASK`).
- Whether Claude Code has its own recording time limit; if it is shorter
  than 5 minutes, use that limit instead.
- Which accessibility roles count as editable (`AXTextField`, `AXTextArea`,
  `AXComboBox`, `AXSearchField`, or a settable `AXSelectedTextRange`).

## Found while building

- Claude Code ignores a new recording start that comes less than about one
  second after a stop, so a cancelled tap waits 1 s before the app is ready.
- The system-wide focused-element query fails (`kAXErrorCannotComplete`) on
  some Macs, so the focus check asks the front app directly. Electron apps
  report no focus even while typing, so "nothing focused" is only trusted in
  Finder.
- Claude Code stops a recording by itself after 60 s of silence or 10 minutes.
  The app now notices the transcript arriving mid-recording and goes back to
  ready, so the next tap does not start a stray recording.
