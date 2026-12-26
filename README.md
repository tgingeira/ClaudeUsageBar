# ClaudeUsageBar

A macOS menu bar app that keeps an eye on your Claude plan limits and extra-usage credits, with **Bit**, a pixel pet whose mood follows your usage.

![The ClaudeUsageBar panel open under the menu bar](docs/images/hero.png)

## What it shows

- **Session (5h) and weekly limits**: how much you've used and when each one resets.
- **Forecasts**: where your week will land at your current pace, or when you'd hit the limit.
- **Extra-usage credits**: what you've spent this month and, if you set a monthly limit, how much is left. Without a limit, it shows this month's spending and the last 7 days, because Claude doesn't report your credit balance. Spending is shown as a negative amount, because it's money on top of your plan.
- **Week tab**: a chart of your week against an even pace, how much each product used (Claude Code, Chat), Claude Code usage by project on this Mac, and last week's report card.
- **Trophies tab**: Bit's level, XP and achievements.

![The Now, Week and Trophies tabs](docs/images/tabs.png)

## The menu bar and Bit

The menu bar shows your session and weekly usage. When you're locked out, it shows a countdown to the reset instead. If extra credits are being spent, it shows the amount spent this month.

![The menu bar and Bit in different situations](docs/images/states.png)

Bit levels up from good habits:

| Habit | XP |
|---|---|
| A session ends under the limit | +5 |
| A week ends under the weekly limit | +100 |
| You used at least half of that week | +50 more |
| Each week of your streak | +25 |
| An achievement | +50 |

Spending extra credits costs 10 XP per unit of currency (€1, $1…), though Bit never loses a level. New levels add a leaf, a sparkle, a scarf and finally a crown.

![Bit's moods and levels](docs/images/bit.png)

### Floating Bit

Turn on **Show floating Bit** in the ⚙️ menu to put a larger Bit on your screen. Underneath, it shows your session and weekly usage with a timer to each reset, and the extra-usage credits you've spent this month. It stays on top in every Space, including over full-screen apps.

![Floating Bit with plenty left, close to a limit, and paying with extra credits](docs/images/floating.png)

The credits line is hidden when extra usage is off. If another limit locks you out, such as the weekly Opus one, it gets its own line.

- **Drag** it anywhere. It remembers its spot.
- **Click** it to open the panel.
- **Right-click** it to refresh or hide it.

## Themes

Pick one of nine from the ⚙️ menu. Bit changes with the theme too:

| Theme | Bit is |
|---|---|
| Minimal | a blob |
| Terminal | a little monitor |
| 8-bit RPG | a slime |
| Terracotta | a clay pot |
| Synthwave | an arcade ghost |
| Newspaper | a mug of coffee |
| Bubblegum | a bunny |
| Forest | a mushroom |
| Ocean | a crab |

![The nine themes](docs/images/themes.png)

## Notifications and alarms

You get a notification when:
- a limit crosses Claude's warning level (75%) or critical level (90%), or reaches 100%
- a limit that got that high resets
- your session is on pace to fill within 15 minutes
- the weekly forecast says you'll run out before the reset
- a session starts costing credits
- your credit spending this month passes another €25 (change the step or switch it off in the ⚙️ menu)
- a new weekly report card is ready
- you unlock an achievement

Hitting 100% and the reset after it also sound an alarm, which you can switch off in the ⚙️ menu. Close to a limit, the app checks every 1–2 minutes instead of every 5.

![Example notifications](docs/images/notifications.png)

## Install

Requires macOS 14 or later, the Xcode command line tools, and a signed-in [Claude Code](https://claude.com/claude-code).

```sh
./build.sh --install     # builds and copies the app to ~/Applications
open ~/Applications/ClaudeUsageBar.app
```

From the ⚙️ menu you can turn on **Launch at login**. Press **⌥⌘U** anywhere to open the panel.

## How it works

- **Usage data:** the app reads Claude Code's sign-in token from your Keychain (item `Claude Code-credentials`). It asks Claude's usage endpoint for the same numbers you see on claude.ai → Settings → Usage. The token is only read: never refreshed, changed or stored anywhere else.
- **Per-project usage:** estimated from Claude Code's local session logs in `~/.claude/projects`. It only covers this Mac, while the limits, credits and product split are for your whole account.
- **Saved data:** history for the chart and forecasts is stored in `~/Library/Application Support/ClaudeUsageBar/`. Settings, XP and achievements are kept in the app's preferences.

## Regenerating these images

The images above use made-up demo data. Docs mode needs no network access and changes no saved state:

```sh
./build.sh
CUB_DOCS_DIR="$PWD/docs/images" ./ClaudeUsageBar.app/Contents/MacOS/ClaudeUsageBar
```

## License

MIT. See [LICENSE](LICENSE).
