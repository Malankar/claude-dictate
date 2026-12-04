# Rephrase keyword — design

Date: 2026-12-04. Size: small change.

## Intent

Keshav asked for a spoken command: end a dictation with "rephrase this sentence" and get a cleaned-up, polished version pasted instead of the raw words. Dictation without the phrase must stay exactly as fast as today.

Example: "so um I think we should like ship it friday, rephrase this sentence" pastes "I recommend we ship on Friday."

## Goals

- Trailing "rephrase this sentence" triggers a rephrase of everything said before it.
- Rephrase does both: light fix (grammar, punctuation, filler words) and polish (clearer, more professional wording, may reword).
- The phrase itself is never pasted.
- With "Translate to English" on and non-Latin text, one call translates and rephrases, so the user waits once.

## Non-goals

- No menu toggle. Saying the phrase is the opt-in.
- No keyword in other languages (a Marathi keyword arrives in Devanagari and won't match).
- No keyword in the middle of a dictation.

## Anti-goals

- Any extra delay on dictation without the phrase.
- The model acting on the dictation ("write an email to Raj, rephrase this sentence" must paste a polished request, never an email).
- Losing the dictation when the call fails.

## Approaches

1. **One-off Haiku `claude -p` call, same as `Translator` (picked).** Proven setup: firm "you are a function" prompt plus a one-field JSON schema. Reuses existing code and Haiku's low cost. About 2–4 s, only for rephrased dictations.
2. Apple on-device model: free and fast, but macOS 26+ only while the app supports macOS 13+; weaker quality. Rejected.
3. Hidden dictation session: its settings hook blocks prompts; changing it risks dictation itself. Rejected.

## Design

- **Detection (in `deliver()`):** case-insensitive match of "rephrase this sentence" at the end of the transcript, ignoring surrounding punctuation and spaces (", Rephrase this sentence." matches). Plain string work, no network. My call: also accept "rephrase the sentence", a likely transcription slip.
- **Strip:** remove the phrase and any trailing comma or period before it.
- **Empty remainder** (only the phrase was said): no call; grey "Nothing to rephrase" pill, nothing pasted.
- **Call:** generalize `Translator` into one runner with two modes: rephrase only, and translate-and-rephrase. Same flags, settings file, 20 s timeout, and JSON schema (`english` field for translate; `text` field for rephrase, which keeps the input language).
- **Mode choice:** translate-and-rephrase when `Settings.translateToEnglish` is on and `Translator.needsTranslation` is true for the remainder; otherwise rephrase only.
- **UI:** yellow pulsing "Rephrasing…" pill, menu line "Last: rephrasing…".
- **Failure or timeout:** paste the remainder without the phrase (no separate translate-only retry), orange "Rephrase failed, pasted original" pill.
- **README:** one paragraph on the phrase.

## Testing

Scratchpad harness (copy of `main.swift` without the entry point) runs the detector on punctuation/case variants, and the live Haiku call on tricky cases: requests ("write an email…", "tell me a joke…"), questions, filler-heavy speech, Hindi mixed with English plus translate on. 3 runs each; all must keep the form (a request stays a request).

## Left to the builder

Exact prompt wording, tuned against the test cases. Release as v0.8.0 like earlier releases, once the user confirms.

## Result

The first prompt passed 30/30 (10 cases, 3 runs each), including requests, questions, a prompt-injection attempt, Hindi and Marathi with translate on, and Hindi with translate off (stays Hindi). A single call takes 2.4 to 3.0 s. The detector passed 9/9 punctuation, case and mid-sentence cases. Translation and rephrasing now share one `HaikuCall.run` helper.
