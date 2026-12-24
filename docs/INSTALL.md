## Install

All releases are on the [Releases page](https://github.com/Malankar/claude-dictate/releases/latest).

### Before you start

- A Mac with macOS 13 or later (Apple silicon or Intel).
- One of these two tools, installed and signed in:

  - [Claude Code](https://claude.com/claude-code) with your Claude subscription.
    Voice dictation does not work when it uses an API key.

    ```sh
    claude auth login
    ```

  - [Antigravity CLI](https://antigravity.google/docs/cli/install) with your
    Google account, to use Gemini.

    ```sh
    agy login
    ```

### macOS

1. [**Download VoiceHitch.dmg**](https://github.com/Malankar/claude-dictate/releases/latest/download/VoiceHitch.dmg),
   open it, and drag VoiceHitch into your Applications folder.

   VoiceHitch is not signed with an Apple Developer certificate, so macOS
   blocks it the first time you open it.

2. Open Terminal and run:

   ```sh
   xattr -d com.apple.quarantine /Applications/VoiceHitch.app
   ```

   This removes the "downloaded from the internet" mark, so macOS opens the
   app without the warning.

   > If you'd rather not use Terminal: open VoiceHitch once (you'll see
   > "Apple could not verify VoiceHitch…"), click **Done**, not "Move to
   > Bin". Then go to **System Settings → Privacy & Security**, scroll down,
   > and click **Open Anyway** next to VoiceHitch. Confirm with your
   > password.

3. Open VoiceHitch. A microphone icon appears in the menu bar.

4. Allow the microphone when asked, and turn on VoiceHitch under
   **System Settings → Privacy & Security → Accessibility**. It needs
   Accessibility to see the Fn key and to paste for you.

VoiceHitch starts with Claude. To use Gemini, open **Provider** in the menu and
choose it.

On the first run with a provider, VoiceHitch may show a "One-time setup" dialog:
the tool asks whether to trust the empty folder VoiceHitch runs it in. Choose
**Approve**.

When the menu-bar item says "Ready: hold Fn to dictate", you're set. Hold
**Fn**, speak, and release.

### Upgrade

Download the new `VoiceHitch.dmg`, drag it into Applications, and choose
**Replace**. Run the `xattr` command from step 2 again, then open the app. The
old copy quits by itself.

A new version is a new app to macOS, so it may not ask for Accessibility again.
If the menu says "Allow VoiceHitch under Accessibility", switch VoiceHitch
off and on in **Privacy & Security → Accessibility**.

### Coming from ClaudeDictate

VoiceHitch is the new name of ClaudeDictate. "Restart to Update" in the old app
installs it and keeps your settings and permissions; the file in Applications
keeps its old name, `ClaudeDictate.app`. If you install from `VoiceHitch.dmg`
instead, delete `ClaudeDictate.app` afterwards, so you do not have it twice.

### Uninstall

1. Quit VoiceHitch from its menu-bar icon.
2. Delete `/Applications/VoiceHitch.app`.
3. Remove it from **Privacy & Security → Accessibility** and **Microphone**.
4. Optionally delete its data folder:

   ```sh
   rm -rf ~/Library/Application\ Support/ClaudeDictate
   ```
