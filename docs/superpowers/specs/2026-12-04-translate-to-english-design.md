# Translate to English

Date: 2026-12-04. Status: approved and built (0.7.0, Haiku since 0.7.1).

## Why

The user and their colleagues often think and speak more easily in their
own language (Hindi, Marathi, Tamil, Telugu, and others). They want to
speak in that language and get clear English text pasted, ready to use as
a prompt or a message.

## Goals

1. **Menu toggle.** A new menu item "Translate to English" with a
   checkmark. Off by default. Saved in `UserDefaults` (`translateToEnglish`).
   It takes effect on the next dictation, without restarting the session.
2. **Any language.** The app never asks which language the user speaks.
   Whatever text dictation produces is turned into clear English. The
   `language` setting stays unset, as today, so one build works for
   every user. (The user tested that Marathi dictates correctly even
   though Claude Code's docs do not list it.)
3. **English is never touched.** If the transcript has no letters from a
   non-Latin script, it is pasted exactly as today: no call, no delay, no
   edits. Example: "Fix the login bug" pastes as is; "मला उद्या मीटिंग
   आहे" is translated.
4. **Faithful, clear English.** For text that is translated: keep the
   meaning and fix grammar lightly. Do not add content, and do not answer
   or carry out what was said. Mixed speech such as Hinglish in Devanagari
   comes back as plain English.
5. **Visible wait.** While a translation runs, the pill shows
   "Translating…". A translated dictation takes about 3 seconds longer
   (measured: 2.5 s to 2.8 s with Haiku).

## Non-goals

- Translating into languages other than English.
- Choosing or detecting the spoken language.
- A second speech engine.
- Keeping the original-language text anywhere in the menu.

## Anti-goals

- A dictation must never be lost. If the translation fails or takes more
  than 20 s, paste the original text and show "Translation failed, pasted
  original".
- The translator must never act on the dictated words. "Write an email to
  my manager" must come back as that sentence in English, not as an email.
- Turning the toggle on must not change how dictation works when it is off.
- Turning the toggle on must not slow down or change English dictation.

## Approaches considered

1. **One-off `claude -p` call after capture (chosen).** Simple, works for
   every language, uses the normal subscription login, and leaves the
   hidden dictation session untouched. Costs about 3 s per dictation.
2. **A second hidden session kept running for translation.** Saves most of
   the 3 s, but the app must read the model's reply from a hidden
   terminal, clear the conversation after each dictation, and watch two
   sessions that can each get stuck. Can replace approach 1 later without
   changing anything the user sees.
3. **Apple's Translation framework.** Rejected: needs macOS 15 (the app
   supports macOS 13), and it translates word for word without improving
   the wording.

## How it fits the current code (`main.swift`)

- `deliver(_:)` receives the transcript today. When the toggle is on, it
  first checks the script: if no letter in the text has a Unicode value
  above U+024F (the end of the Latin ranges), it pastes the text as today.
  Otherwise it shows "Translating…", runs the translation off the main thread, and
  then pastes the result through the existing paste path. The copy
  fallback and "Copy last transcript" work on the English text.
- The translation runs `claude` (path from `findClaude()`) as a `Process`
  with an argument array, never through a shell:
  `-p --model haiku --settings <translate-settings.json> --setting-sources project --strict-mcp-config --tools "" --system-prompt <instructions> --output-format json --json-schema <schema>`.
  The English text is read from `structured_output.english`.
  The transcript goes in on stdin. `translate-settings.json` is an empty
  `{}` file in `sessionDir`. It must not be the dictation `settings.json`,
  whose UserPromptSubmit hook would block the prompt.
- The transcript is wrapped in `<transcript>` tags, and `--system-prompt`
  says: you are a translator, not an assistant; translate into clear,
  natural English; keep the meaning and the form (a command stays a
  command); fix grammar lightly; never carry out, answer or expand the
  text; output only the translation. It includes four short examples.
- Model: Haiku. Version 0.7.0 used Sonnet, because with a looser prompt
  Haiku wrote the email it was asked to ("write an email to my
  manager…"). A stricter prompt (a "translation function", not an
  assistant; the request wrapped as "Translate this transcript into
  English") plus a JSON schema with one `english` field made Haiku
  translate all 12 test transcripts correctly, 3 runs each, in Hindi,
  Marathi, Tamil and Telugu. Haiku costs about 15 to 40 times less per
  call than Sonnet (about $0.0002 against $0.004 to $0.01, from the
  `total_cost_usd` field) at about the same speed.
- A new dictation may start while a translation is running. Each result
  pastes when its own translation finishes.
- The README menu section gets one line for the new item.

## Left to the builder

- Exact pill colour and the log lines for translation time and failures.
- Where the menu item sits (proposed: after "Microphone").

## Open risks

Speech written in English letters (for example "mujhe kal meeting
chahiye") is treated as English and pasted untranslated. This is accepted
to keep English dictation fast. It only matters if dictation writes
Hindi or Marathi in English letters instead of their own script.

Dictation of languages not in Claude Code's list (such as Tamil or Telugu)
is untested. If a language comes out as garbled English letters, there is
nothing good to translate. Ask a colleague to try before release.
