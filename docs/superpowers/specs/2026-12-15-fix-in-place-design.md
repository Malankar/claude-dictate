# Fix the typed words in place when a dictation ends

## Why

The words typed while the user speaks are Claude Code's first guess. Its final
transcript sometimes drops or changes words. Today `LiveTyper.finish` deletes
everything from the first difference to the end in one go, and the rest is
pasted back. The user sees most of their text vanish and pop back, and asked
for the change to touch only the words that are wrong.

Measured on 2026-12-15 with a spoken test clip and a text box that recorded
every change (ClaudeDictate 0.9.1, Claude Code as installed that day):

- Two of three runs: typed text and final text were equal, nothing was deleted.
- One run: 495 characters were typed, the final text had 397. The live text
  held two extra phrases, 33 characters at the very start and 65 in the
  middle. Because the first difference was character 1, all 495 characters
  were deleted (1.08 s of an emptying box) and 397 had to be pasted.
- The user's own long dictation showed the same pattern: 633 typed, 629 final.

## Goals

- When the final text differs from the typed text, only the parts that differ
  are deleted and retyped. Text that is the same in both stays on screen.
- The text box ends with exactly the final text, as today.
- When fixing in place is not possible or not worth it, the end step works
  exactly as in 0.9.1.

Non-goals: fixes while the recording still runs (`LiveTyper.update`, limit of
40 characters) stay as they are; a faded preview window; any change to how
the transcript is captured.

Anti-goals: text the user did not dictate is changed; a dictation is lost; the
cursor is left somewhere other than the end of the dictated text.

## Approaches

1. Fix only the differing parts in place, moving the cursor with the arrow
   keys (picked by the user). Keeps live typing in the text box and changes
   the least text. Cost: the cursor visibly travels, and arrow keys must
   behave like plain cursor moves in the app in front.
2. A faded preview in our own window, with the final text pasted once at the
   end. Never edits in the other app, but the words are no longer in the text
   box while speaking, which the user chose in 0.9.0. Not picked.
3. Type only words that have stopped changing. Dropped: the extra phrases
   stayed in the live text for 30 seconds, until the final transcript came.

## Design

### Comparing the texts

A new pure function compares `typed` with `final` and returns the changed
parts, each as: where it starts in `typed`, how many characters to delete,
and the text to put there. The comparison is by words, so a part is whole
words; then the characters that are equal at both ends of a part are cut off
it, so `mind, the` to `mind. The` deletes `, t` and types `. T`.

### Applying it (`LiveTyper.finish`)

A new first step in `finish`, before today's logic:

1. Take the changed parts that do not reach the end of `typed` (the inner
   parts). A part that reaches the end is left to today's logic.
2. Work from the last inner part to the first. For each: press Left Arrow
   until the cursor is at the end of the part, Backspace the wrong
   characters, type the right ones.
3. Press Right Arrow until the cursor is at the end of the text again.
4. Update `typed` to match what the box now holds.

Then today's logic runs unchanged on the new `typed`: delete what differs at
the end, and type out or paste the rest. With no inner parts, the end step is
exactly 0.9.1.

Example, the measured run: Left Arrow to the end of the 65-character phrase,
65 Backspaces, Left Arrow to character 33, 33 Backspaces, Right Arrow back to
the end. 98 characters are deleted instead of 495, and nothing is pasted.

### When it is not used (my calls)

The inner step is skipped, and the end step is exactly 0.9.1, when any of
these holds:

- Fixing in place would delete more than half of what 0.9.1 would delete.
  (A rephrased or translated text shares little with the typed one; replacing
  it whole is cleaner than many small edits.)
- There are more than 12 inner parts.
- A dictation key is physically held down. (Fn turns Left Arrow into Home.)
- Any condition under which `finish` already refuses to touch the text: the
  typer froze as "focus lost", another app is in front, no text box has focus
  for sure.

### Keys and the test seam

- `Keys.move(_ count: Int)`: Left Arrow for a negative count, Right Arrow for
  a positive one, posted like Backspace today (tagged as ours, short pause
  every 20 keys). The events carry the two flags a real arrow key press has
  (numeric pad and function), and no others. (Changed while building: a real
  arrow key always has them, so apps are sure to read the key as an arrow.)
  `Keys.isOurs` also covers the arrow keys.
- `LiveTyper.World` gets `move: (Int) -> Void`. The pretend text box in
  `runLogicChecks()` gets a cursor position, so the checks prove the box text
  and the cursor after every case.
- The wait before the old clipboard is put back (`Keys.settleTime`) counts
  every key sent in the end step, not only the Backspaces.
- One log line with numbers only, never text: how many parts were fixed, how
  many characters were deleted and typed, how many arrow keys were sent, or
  why the in-place fix was skipped.

### Checking real apps

Extra words cannot be produced on demand, so a real dictation cannot test
this. A new flag `--fix-check`, next to `--logic-check` and `--selftest`,
waits 3 seconds, types a fixed sample text into the text box in front, then
applies the end step towards a fixed final text with two inner changes and
one change at the end. The person checks that the box holds the final text
with the cursor at its end. It must be run in a native text view, a Chromium
browser text area, and a terminal prompt before release.

Checked on 2026-12-15 with the 0.9.2 code: a native `NSTextView`, a text area
in Google Chrome, and a line editor in Terminal each ended with exactly the
final text (cursor at the end where it could be read). Slack was not
installed on the test Mac and was not checked.

## Known costs, accepted

- The cursor visibly runs left and back: about 1 second for 500 characters.
- If the app in front does not treat Left and Right Arrow as one character
  each (an open autocomplete list, a custom editor), the fix lands in the
  wrong place. The final text is always in "Copy last transcript".
- As today, the app cannot see the user click or type inside the same text
  box during the end step.

## Left to the builder

- The word comparison algorithm (texts are at most about 2,500 characters).
- Names and where the code sits in `main.swift`.
- The sample texts of `--fix-check`.
- README: one sentence in "How it works".
