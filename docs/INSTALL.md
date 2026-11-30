## Install

All releases are on the [Releases page](https://github.com/Malankar/claude-dictate/releases/latest).

### Before you start

- A Mac with macOS 13 or later (Apple silicon or Intel).
- [Claude Code](https://claude.com/claude-code) installed and signed in with
  your Claude subscription:

  ```sh
  claude auth login
  ```

  Voice dictation does not work when Claude Code uses an API key.

### macOS

1. [**Download ClaudeDictate.dmg**](https://github.com/Malankar/claude-dictate/releases/latest/download/ClaudeDictate.dmg),
   open it, and drag ClaudeDictate into your Applications folder.

   ClaudeDictate is not signed with an Apple Developer certificate, so macOS
   blocks it the first time you open it.

2. Open Terminal and run:

   ```sh
   xattr -d com.apple.quarantine /Applications/ClaudeDictate.app
   ```

   This removes the "downloaded from the internet" mark, so macOS opens the
   app without the warning.

   > If you'd rather not use Terminal: open ClaudeDictate once (you'll see
   > "Apple could not verify ClaudeDictate…"), click **Done**, not "Move to
   > Bin". Then go to **System Settings → Privacy & Security**, scroll down,
   > and click **Open Anyway** next to ClaudeDictate. Confirm with your
   > password.

3. Open ClaudeDictate. A microphone icon appears in the menu bar.

4. Allow the microphone when asked, and turn on ClaudeDictate under
   **System Settings → Privacy & Security → Accessibility**. It needs
   Accessibility to see the Fn key and to paste for you.

On the first run, ClaudeDictate may show a "One-time setup" dialog: Claude
Code asks whether to trust the empty folder ClaudeDictate runs it in. Choose
**Approve**.

When the menu-bar item says "Ready: hold Fn to dictate", you're set. Hold
**Fn**, speak, and release.

### Upgrade

Download the new `ClaudeDictate.dmg`, drag it into Applications, and choose
**Replace**. Run the `xattr` command from step 2 again, then open the app. The
old copy quits by itself.

A new version is a new app to macOS, so it may not ask for Accessibility again.
If the menu says "Allow ClaudeDictate under Accessibility", switch ClaudeDictate
off and on in **Privacy & Security → Accessibility**.

### Uninstall

1. Quit ClaudeDictate from its menu-bar icon.
2. Delete `/Applications/ClaudeDictate.app`.
3. Remove it from **Privacy & Security → Accessibility** and **Microphone**.
4. Optionally delete its data folder:

   ```sh
   rm -rf ~/Library/Application\ Support/ClaudeDictate
   ```
