<p align="center">
  <img src="Icon/icon.png" width="128" height="128" alt="ClaudioStat icon">
</p>

<h1 align="center">ClaudioStat</h1>

<h3 align="center">Your limits. Zero tokens.</h3>

<p align="center">
  Your Claude plan limits, live in the macOS menu bar.<br>
  A refresh costs zero tokens and never touches your login.
</p>

<p align="center">
  <a href="https://github.com/zolferfigueiredo/claudiostat/releases/latest"><img src="https://img.shields.io/github/v/release/zolferfigueiredo/claudiostat" alt="Latest release"></a>
  <a href="https://www.swift.org"><img src="https://img.shields.io/badge/Swift-6.2-orange" alt="Swift 6.2"></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2015%2B-blue" alt="macOS 15 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT license"></a>
  <a href="https://github.com/zolferfigueiredo/claudiostat/actions/workflows/ci.yml"><img src="https://github.com/zolferfigueiredo/claudiostat/actions/workflows/ci.yml/badge.svg?event=pull_request" alt="CI status"></a>
</p>

<p align="center">
  <a href="https://github.com/zolferfigueiredo/claudiostat/releases/latest"><b>Download for macOS</b></a>
  &nbsp;·&nbsp;
  <a href="https://claudiostat.zolfer.com">Try the menu in your browser</a>
</p>

<p align="center">
  <img src="docs/screenshots/claudiostat-menu.png" width="488" alt="The ClaudioStat menu: each limit with its reset, an estimate under Session and Week, pace, budget and Usage history">
</p>
<p align="center"><a href="#screenshots"><b>More screenshots</b></a></p>

## Install

1. [Download the DMG](https://github.com/zolferfigueiredo/claudiostat/releases/latest), open it and drag ClaudioStat to Applications.
2. Open ClaudioStat. It's signed and notarized by Apple, so macOS only asks you to confirm the first time.
3. A setup window finds Claude Code and, if it isn't signed in yet, signs you in through your browser. **Reopen** then shows your numbers in the menu bar.

Or install it with [Homebrew](https://brew.sh/):

```bash
brew tap zolferfigueiredo/claudiostat https://github.com/zolferfigueiredo/claudiostat
brew install --cask claudiostat
```

The usage history, the estimates and the smart alerts are still in a beta of 0.14.0, on the [releases page](https://github.com/zolferfigueiredo/claudiostat/releases). The download above and Homebrew install 0.13.0, without them.

You need:

- macOS 15 or later, on Apple silicon or Intel
- [Claude Code](https://code.claude.com), or the copy the Claude desktop app keeps for itself
- A Claude plan
- ClaudioStat in Applications, for launch at login and updates

## What the letters mean

| | Limit | What it counts |
|:-:|---|---|
| **S** | Session | Your current 5-hour window |
| **W** | Week | All models, this week |
| **F** | Fable | Fable only, this week |
| **P** | Pace | How fast W rose over the last hour, per day. Off by default |
| **B** | Budget | What's left of the week per day, or per working hour, until the reset. Off by default |

Turn on **Resets in …** in Settings, Menu Bar, to add the time to each reset on the line: `S 54% 1h13  W 6% 1d2h  F 3% 1d2h`. The letters and times are dimmed, so the values stand out.

S and W turn orange when they come within 5 points of how much of their window has gone by, and red when they're past it and still rising faster than time goes by. A warning triangle takes the icon's place when Claude flags a limit.

## Features

- **Every reset, counted down.** Open the menu to see when each limit resets and how much of the week you can use per day.
- **Ready for limit resets.** When Claude gives you a limit reset to use, a yellow ↻ appears right of the numbers and the menu says **Reset available**. Claude Code doesn't report resets to other apps yet (checked up to 2.1.355), so until it does, look at [claude.ai's usage page](https://claude.ai/settings/usage).
- **Tells you where it's heading.** Under Session and Week, the menu says how much will be used at the reset, or when a limit runs out. Always as a range, and always marked as an estimate.
- **Remembers 12 months.** **Usage history…** shows what you used by hour, day and week, with the average, the peak, the trend and the time before. It stays on your Mac.
- **Zero tokens.** It sends Claude Code one `get_usage` request and no prompt, so a refresh takes nothing from your limits.
- **Never sees your login.** Signing in runs Claude Code's own `claude auth login` in your browser. ClaudioStat never sees or stores a credential.
- **Shows when tokens are going.** The icon blinks while Claude Code is writing a reply on this Mac.
- **Tells you in time.** Notifications when a limit is reached, when it resets, and when the week hits 80% and 90%. **Smart alerts** speak up when a limit is about to run out too early, when you use far more than usual, when your use speeds up, and when a full limit is almost back.
- **Sleeps when Claude does.** While neither the Claude app nor Claude Code in a terminal is running, it stops asking, and the last numbers dim so you can tell they're old.
- **Speaks 12 languages.** Deutsch, English, Español, Français, Italiano, Polski, Português, Русский, Українська, 中文, 日本語 and 한국어. It starts in your Mac's language, and **Language** in Settings changes it.
- **Native and tiny.** A small Swift app with no Dock icon. It can launch at login and installs updates in one click.

## Screenshots

<p align="center">
  <img src="docs/screenshots/claudiostat-menubar-app.png" width="317" alt="The menu bar line with the app icon: S, W, P and B">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/claudiostat-menubar-star.png" width="369" alt="The menu bar line with the plain star: S, W, F and B">
</p>
<p align="center"><sub>The menu bar line, with the app icon (S, W, P and B) or the plain star (S, W, F and B)</sub></p>

## How it works

Every refresh, ClaudioStat runs your installed Claude Code once, headless, and sends it one `get_usage` control request: the same numbers as `/usage`. No prompt goes with it, so it costs zero tokens.

- It looks for `claude` in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`, then for the copy the Claude desktop app keeps in `~/Library/Application Support/Claude/claude-code`.
- Claude Code uses its own login. **Sign In** runs `claude auth login`, which finishes in your browser, and removing a profile runs `claude auth logout`. ClaudioStat never sees or stores a credential. It keeps only each profile's email, from `claude auth status`, to name it.
- The usage history is kept in `~/Library/Application Support/com.zolfer.claudiostat/usage-history.json`: percentages by the hour, for 12 months, and nothing about what you asked. It never leaves your Mac.
- Hooks, plugins and MCP servers are off for that run, and no session is saved.
- To know when Claude Code is writing a reply, it watches the session files in `~/.claude/projects` and in each shown profile's folder, and reads the end of the one that changed. It keeps and sends nothing.
- **Check for updates…** asks GitHub for the newest release and sends nothing about you, and an update downloads from that release. An update installs only if it's signed by the same developer, and only into the copy in Applications. While it installs, a window shows each step under a loading bar; **Reopen** then starts the new version. When an automatic check finds a new version, its question opens by itself, once per version. Before you choose, it lists what's new in each version since yours, in the app's language.
- It counts the copies in use: a random ID made for this copy, that it was installed, updated or used that week, ClaudioStat's version, the macOS version and the chip type go to `stats.zolfer.com`: when it's first opened, when it's updated and otherwise once a week. No name, account or profile is sent, nor anything about how you use Claude, your IP address isn't stored with it, and the data is deleted after 2 years. **Send usage data** in General turns it off, which also deletes the ID.
- Only one copy runs at a time: opening another one, say from the DMG, quits the copy already running.

<details>
<summary><b>Every setting</b></summary>

- **Settings…** (⌘,) opens a window with four tabs:
  - **General**, in three parts:
    - **App**: **Language** picks one of the 12. **Pause when Claude is closed** (off): while neither the Claude desktop app nor Claude Code in a terminal is running, nothing refreshes and the last numbers dim. It looks for a running `claude` every minute and when you open the menu. Hidden when neither is installed. **Refresh rate** 1, 3 (default), 5 or 10 minutes. **Send usage data** (on).
    - **Profiles**: one per Claude account, each in its own Claude Code folder and named by its email. Each row has a switch on the left: the ones switched on fill the bar, one after another, and the last one on stays on. Under its name, the Claude Code folder it is linked to. On the right, a pencil renames it, a folder links it to another folder and a trash can removes it. **Add profile…** sits on the Profiles title. With none, the menu bar says **Add a profile** and the menu offers **Add profile…**.
      - **Add profile…** signs in to another account through your browser and switches it on, into a new folder: `~/.claude-2`, `~/.claude-3` and so on. With no profile left, it signs `~/.claude` in instead.
      - The folder links the profile to another Claude Code folder you use, like `~/.claude-work`. Its name and switch stay, and the folder keeps its login: it signs in only when the folder has none. Its readings and its history start over, as that folder may hold another account.
      - The pencil gives it a name of your own, shown instead of its email: the row says "Personal (you@example.com)". Left empty, the email comes back.
      - The trash can removes it after asking, `~/.claude` included, with its history, and signs it out of Claude Code with `claude auth logout`. For `~/.claude` that is the login Claude Code uses in Terminal too. The folder stays.
      - When the first profile switched on is signed out, the menu says **Sign in to Claude Code…**, which signs it in again.
      - When Claude turns the profile's usage checks away for a while, the last numbers stay, faded, and ClaudioStat waits 25 minutes before it asks again. The menu says **Claude paused usage checks. Sign in again…**, which signs the same profile in again for a new login that works right away.
    - **Notifications**: a limit reached, its reset, and the week at 80% and 90%. All on. **Smart alerts**: Off, Low (default), Medium or High, which says how readily they speak up.
  - **Menu Bar**: **Display**: icon and text, icon only or text only, with the app icon or a plain star. A letter without a value yet is left out, and with none the bar shows just the icon. **Compact text** (on) puts the text on two lines. **Background** (off) puts a soft rounded background behind the icon and text.
    Under **Data**: whether the menu bar starts with the profile's name (off), **Resets in …** (off), whether it shows P and B (off), whether P and B count per day or per hour (**Pace and budget**), and **Daily working time**: the hours a day you use Claude, 24 down to 4 (8 by default), so P and B leave out the rest of the day.
    Under **Show activity**: **Icon** (on) and **Text** (off) pick what blinks while Claude Code writes a reply.
  - **History**: the same view as **Usage history…** in the menu.
  - **About**: the version, **Check for updates…** and the website. Once you have run a beta, also **Check for beta releases**, on from then: it stays there in the final versions, and off stays off. Without it you are never offered a beta.
- **Show usage details** (on): every limit with its reset countdown and, under Session and Week, an estimate once there is enough to go by. Then pace and the budget. With several profiles shown, each in its own block or submenu.
- **Reset available**, with a yellow ↻: only while a profile has a limit reset to use, and with its name when several are shown. It uses nothing by itself.
- **Usage history…** opens the estimates and what was used by hour, day or week. The arrows page back through 12 months. With several profiles, a menu at the top picks one.
- **Refresh** (⌘R).
- **Launch at login** (from the Applications folder) and **Keep in Dock**.
- **Check for updates…**, and **Check automatically** daily, weekly or never: daily by default in a beta, weekly in a final version. A beta also has hourly, which stays once you pick it.

</details>

<details>
<summary><b>How pace, budget and the colors are worked out</b></summary>

**P** is how fast W is rising over the last hour, per day (times the working time, 8 hours by default) or per hour, following **Pace and budget** under Data. It shows "-" in the menu, and stays out of the menu bar, until there's a reading from 10 minutes ago. Until the readings cover the hour, it's measured over what they cover. After a pause, the rise is spread over the whole gap.

**B** is what's left of the week split over the days (or working hours) until the weekly reset, a partial last one counting in full, rounded down: 35% left with 1d 17h to go is 17% a day, or 0.8% an hour with a 24-hour working time. Per hour, the menu says how many working hours it is spread over.

S and W change color against their time mark, how much of their window has gone by: 2 hours into the 5-hour session, the mark is at 40%.

- **Orange**: within 5 points under the mark, at it, or past it.
- **Red**: past the mark and still rising faster than the mark moves, 20% an hour for S and 0.6% an hour for W. S's rise is measured over the last 30 minutes (from 10 minutes of readings, like P), W's over the last hour.

**P** turns orange once it's over B, and red 10 points past it.

A warning triangle replaces the icon when Claude itself flags a limit: locked out, or its severity is anything but normal.

</details>

<details>
<summary><b>How the history, the estimates and the smart alerts are worked out</b></summary>

**The history** adds up how much S and W rise between readings, hour by hour. By hour it shows the session limit, by day and week the weekly limit, and a week runs from reset to reset. While the Mac sleeps, or ClaudioStat is closed or paused, there are no readings: that time is shaded, and what was used meanwhile is counted when readings come back, in a faded bar. What was used before a reset in that time is never seen, so it isn't counted. Within a session or week, only what goes beyond its highest reading counts. The average counts every bar since the first reading. The trend sets the last 3 hours, 7 days or 4 weeks against as many before, without the one still running, and calls less than 10% steady.

Another account in the same profile starts it over. ClaudioStat asks Claude Code for the account's email when it opens, after the setup, and when a limit resets at another time than expected, as after `/login` in a terminal. Without an answer it goes on as the same account and asks again at the next reading. The same email in two organizations looks like one account.

If the file can't be read or written, ClaudioStat keeps working and the window says so. A damaged file is set aside, not deleted.

**The estimates** say what happens if you keep your rate. Both are ranges, as Claude Code only gives whole percents.

- **Session**: from the last 30 and the last 60 minutes. It needs 30 minutes of the session without a gap and a rise of 3%.
- **Week**: from the last 24 hours and the last 7 days. It needs a full day of readings, and another one after a gap of more than a day.

**Smart alerts** come at most once per limit window for each reason, one at a time, and not within 60 minutes of the last alert (45 on Medium, 30 on High), except the two that say a limit runs out: those don't wait. There are none while a limit is reached, on the first reading after ClaudioStat opens or after a gap, and none when one of the other notifications goes out for the same reading.

| | Low | Medium | High |
|---|---|---|---|
| The session runs out this long before its reset | 60 minutes, from 70% used | 30 minutes, from 50% | 15 minutes, from 30% |
| The week runs out this long before its reset | 24 hours, from 50% used | 12 hours, from 30% | 6 hours, from 20% |
| The last 30 minutes against the 30 before | 3 times, and 15% more | 2 times, and 10% more | 1.5 times, and 8% more |
| The last hour against your usual hour, after 20 hours of use | 3 times, and 30% | 2 times, and 20% | 1.5 times, and 15% |
| The reset is near, 30 minutes or a day for the week | from 80% used | from 60% | from 40% |

</details>

## Build from source

```sh
./scripts/build.sh
```

It runs the tests, builds a universal app and writes `dist/ClaudioStat-<version>.dmg`. It needs Xcode 26 (Swift 6.2 or later). Every intermediate goes to a folder under `.cache/` that is deleted when the script ends. `./scripts/install.sh` also installs that app in `/Applications` and opens it.

To try a change, run `./run.sh`. It builds a debug copy in `.cache/run`, quits any running ClaudioStat and opens the new one.

`./run.sh -testNotifications YES` also shows every notification, to check how they read: Week at 80% and 90% and each limit reached, 8 seconds apart. The installed app does the same with `open -a ClaudioStat --args -testNotifications YES` once quit.

CI builds and tests every pull request that changes more than texts and helper scripts on macOS, counting any compiler warning as an error. It also runs shellcheck on the scripts, fails a pull request that changes the app without raising its version in `Info.plist`, and fails one whose version has no release notes.

Each version's notes are `release-notes/<version>.json`: its `version`, its `date` and, for each of the 12 languages, the same lines saying what changed. Write it in the pull request that raises the version.

`./scripts/release.sh` makes the notarized DMG for sharing, using the version in `Info.plist`, and publishes it as a GitHub release of the current commit, which must be pushed. The release's text is the English notes, and its `latest.json` carries the notes of every version (betas only in a beta), which the app shows before it updates.

A version with a `-`, like `0.14.0-beta.1`, is a beta: pushed to the branch `beta`, it becomes a pre-release, and the cask stays on the last final version.

Raising the version is the release: a push to `main` that changes `Info.plist` is released by `.github/workflows/release.yml`, and no other merge starts it. `dev` works the same way for betas, which become pre-releases: both change only through a pull request. A throwaway virtual Mac on z's Mac runs `./scripts/release.sh build`, then a self-hosted runner on the Mac that holds the Developer ID key runs `./scripts/release.sh sign`, so the key never leaves its keychain. No pull request starts it. The runner, set up once on that Mac:

1. On GitHub, open Settings > Actions > Runners > New self-hosted runner (macOS, ARM64), and download it into `~/www/actions-runner/claudiostat` as that page shows.
2. From a terminal where `gh` and Homebrew are on the PATH (the runner keeps that PATH), run `./config.sh --url https://github.com/zolferfigueiredo/claudiostat --token <the token on that page> --labels release --name claudiostat-mac --unattended`, then `./svc.sh install`. Then run `plutil -remove SessionCreate ~/Library/LaunchAgents/actions.runner.zolferfigueiredo-claudiostat.claudiostat-mac.plist` and `./svc.sh stop && ./svc.sh start`: with its own session, the runner can't use the login keychain, and `codesign` fails with errSecInternalComponent. The runner then starts at login, and `~/www/actions-runner/run.sh` starts every runner in that folder.
3. Under Settings > Actions > General > Fork pull request workflows, choose "Require approval for all external contributors", so a fork's pull request can't reach the runner.
4. On the first release, let the runner control Finder, and let `codesign` and `notarytool` use the keychain.

While that Mac is off or logged out, the sign job waits; Re-run failed jobs retries it with the same build.

## Disclaimer

Unofficial. Not affiliated with or endorsed by Anthropic. It relies on an experimental Claude Code API that may change or stop working at any time.

## License

[MIT](LICENSE)

---

<p align="center">
  If ClaudioStat is useful to you, please consider giving it a ⭐<br>
  It helps other Claude users find it. Thank you!
</p>

<p align="center">
  Made with ❤️ for the Claude community by <a href="https://zolfer.com">zolfer.com</a>
</p>
