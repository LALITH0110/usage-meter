# Usage Meter

A small macOS menu bar app that shows how much of each Claude Code, Codex, Antigravity and Grok plan you have used.

I have used many open source usage meters, and all of them had some problem:

- Some did not update, not even every 5 minutes.
- Some made me sign in again every 2 days. With more than 5 accounts, I had to sign in again to at least one of them every day.
- Some want a cookie or a session key copied out of your browser, and stop working when it expires.
- Some only know Claude, or only show one account.
- The big ones have so much code that changing something yourself is hard.

So I made this one:

- **It is lightweight.** About 1,100 lines of Swift, and nothing else to install.
- **There is no extra sign-in.** It asks the command line tools you already use, with the sign-in they already have.
- **It checks every account about once a minute**, however many you have.
- **It is your code.** Read it, change it, and make it yours.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="426" alt="The Usage Meter panel with five made-up accounts, each with bars for its limits and the time until they reset">
</picture>

## What it supports

- Claude Code, Codex, Antigravity and Grok, through their command line tools (`claude`, `codex`, `agy` and `grok`)
- Several Claude Code and Codex accounts at once, each in its own settings folder
- macOS 14 and later, on Apple silicon and Intel

The menu bar icon has one bar per account. Click it to see every limit and when it resets. Click an account for more details and the command that starts the tool with that account.

## Install

You need Apple's command line tools with Swift 6 or later (`xcode-select --install`), and at least one of the tools above, signed in.

1. Press the green **Code** button on this page and copy the address.
2. In Terminal, type `git clone`, a space, paste the address, and press Return.
3. Build the app and open it:

   ```sh
   cd usage-meter
   ./build.sh
   ```

This builds the app on your Mac, puts `Usage Meter.app` into `~/Applications` and opens it. Run it again to update. `./build.sh --no-install` only builds, into `build/`.

To remove it, turn off "Open at login", quit the app and delete `~/Applications/Usage Meter.app`. `defaults delete local.usage-meter` removes its saved setting.

## Accounts

Usage Meter finds your accounts by itself when it starts:

- Claude Code: `~/.claude`, and every folder in your home folder whose name starts with `.claude` and that has a `.claude.json` file in it
- Codex: `~/.codex`, and every folder whose name starts with `.codex` and that has an `auth.json` or `config.toml` file in it
- Antigravity and Grok: one account each, if the command is installed

To choose the accounts, their names and their order yourself, create `~/.config/agent-accounts.json`:

```json
{
  "accounts": [
    { "name": "work", "tool": "claude", "folder": "~/.claude-work" },
    { "name": "personal", "tool": "claude" },
    { "name": "codex", "tool": "codex" },
    { "name": "grok", "tool": "grok" }
  ]
}
```

- `name` has 1 to 48 letters, digits, `_` or `-`, starts with a letter or digit, and is used only once.
- `tool` is `claude`, `codex`, `antigravity` or `grok`. Entries with another tool are skipped.
- `folder` is the settings folder of a Claude Code or Codex account. Leave it out for the normal one (`~/.claude` or `~/.codex`).

If a command is installed in an unusual place, Usage Meter may not find it when it is opened from the Finder. A link to it in `~/.local/bin` helps.

Quit and open Usage Meter again after a change. If the file has a mistake, the panel says what it is and shows the accounts it finds by itself. [agent-msg](../../../agent-msg), which lets Claude Code and Codex sessions message each other, reads the same file.

If `XDG_CONFIG_HOME` is set, the file belongs in that folder. Apps opened from the Finder don't see variables set in your shell.

## If the icon does not show up

On macOS 26, look in System Settings > Menu Bar and allow Usage Meter there. macOS closes the app when its icon is not allowed.

## Privacy

- Usage Meter opens two kinds of files: your accounts file, and the `.claude.json` file of each Claude Code account. From `.claude.json` it takes the saved usage and the email address. It ignores the rest, which can include keys for MCP servers you added.
- It never opens the keychain or the files where the tools keep your passwords and sign-in tokens. For Codex's `auth.json` it only checks that the file exists.
- It sends nothing itself and has no network code. It runs each tool's own usage command, and that tool talks to its own service as usual.
- The usage commands don't call a model, so checking doesn't use up your plan.
- It saves one setting, "Hide emails". The tools may update their own files when they run.

"Hide emails" replaces the email addresses in the panel, which helps when you share your screen. The names of your accounts stay visible, and `--print` still prints the addresses.

## How the numbers are read

Usage Meter checks each account about once a minute.

| Tool | What it runs | Where the numbers come from |
| --- | --- | --- |
| Claude Code | `claude -p /usage` | the usage that Claude Code then saves in `.claude.json` |
| Codex | `codex app-server` | its answers to `account/read` and `account/rateLimits/read` |
| Antigravity | `agy usage --json` | the command's output |
| Grok | `grok usage --json` | the command's output |

All percentages are the part you have used. These are internal details of each tool, not a promise by its maker. An update can change them. Usage Meter then usually shows an error for that account until it is adapted.

## Change it

It is made to be changed. Each file does one thing, and `./build.sh` builds and restarts the app in about 10 seconds.

| To change | Look in |
| --- | --- |
| how a tool's numbers are read, or to add a tool | `Sources/UsageMeter/Readers.swift` |
| which accounts and commands are found | `Sources/UsageMeter/Accounts.swift` |
| how often it checks, and the menu bar icon | `Sources/UsageMeter/Model.swift` |
| how the panel looks | `Sources/UsageMeter/Panel.swift` |

```sh
swift test
```

The tests need Xcode 16 or later, or a Swift 6 toolchain from [swift.org](https://www.swift.org/install/). The build itself only needs the command line tools.

The program also has a few options for trying things out:

```sh
./build.sh --no-install
app="build/Usage Meter.app/Contents/MacOS/UsageMeter"
"$app" --demo                                  # made-up accounts, runs no tools (quit Usage Meter first)
"$app" --print                                 # check your accounts once and print their limits
"$app" --snapshot docs/panel-light.png         # draw the panel with made-up accounts
"$app" --snapshot docs/panel-dark.png --dark
```

## Tested with

macOS 26.7 on Apple silicon, with Claude Code 2.1.358, Codex 0.180.0, Grok 2.0.6 and Antigravity 1.6.4.

## License

[MIT](LICENSE)

Usage Meter is not affiliated with Anthropic, OpenAI, Google or xAI.
