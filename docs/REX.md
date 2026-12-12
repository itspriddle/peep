# Peep in Rex panes

[Rex](https://www.superlogical.com/rex) is a terminal multiplexer for the Mac. Peep can show a
rendered Markdown file inside a Rex pane, next to your shell or editor, with the same renderer,
themes, and settings as a Peep window. You read and scroll it with the keyboard or the mouse,
and Rex stays the active app the whole time.

Peep does this by laying its own window over the pane. The pane runs `peep rex view`, a small
program that keeps the pane's last row as a status line and passes the keys you type on to
Peep. The page above it is Peep's: scrolling, selecting text, clicking links, and diagrams work
as they do in a window. When the pane moves or resizes, or you switch Rex tabs, Peep's window
follows it.

## Requirements

- Rex and Peep on the same Mac, with the pane shown in a Rex window on that Mac's screen. Peep
  finds the pane on screen, so a remote Rex server, or a pane you're viewing from another Mac's
  Rex client, isn't supported. A pane no Rex window here shows just says so.
- The `peep` command line tool (**Peep > Install Command Line Tool…**, or Homebrew's cask).
- Rex's `rex` command, which Rex puts in every pane (`REX_BIN_DIR`).

Run `peep rex doctor` in a Rex pane to check all of this (see [Doctor](#doctor)).

## Viewing a file in this pane

```text
peep rex view [--theme ID] FILE
```

Run it in a Rex pane. Peep starts in the background if it isn't running, and the page appears
over every row of the pane but the last. The page reloads when the file is saved, keeping your
place.

The page takes the terminal's colors: Peep reads the pane's foreground, background, and palette
and builds a theme from them, and follows Rex's light and dark switch. `--theme` picks one of
Peep's themes instead (any id from `peep --list-themes`). A document's `peep.theme` frontmatter
doesn't apply in panes.

Links to other Markdown files open in the same pane, with back and forward; links to web pages
open in your browser.

### Keys

Type these in the pane (the page itself never takes the keyboard, so Rex's own shortcuts keep
working):

| Keys                         | Does                                              |
| ---------------------------- | ------------------------------------------------- |
| `j` / `k`, Down / Up         | Scroll a line                                     |
| `d` / `u`                    | Scroll half a page                                |
| Space / `b`, Ctrl-F          | Scroll a page                                     |
| `g` / `G`                    | Go to the top / the end                           |
| Backspace or `H` / `L`       | Back / forward                                    |
| `/`                          | Find (Enter searches, Esc cancels)                |
| `n` / `N`                    | Next / previous match; Esc ends the find          |
| `+` / `-` / `0`              | Zoom in / out / actual size                       |
| `c`                          | Copy the selected text                            |
| `o`                          | Open the file in a Peep window at the same place  |
| `r`                          | Read the terminal's colors again                  |
| `?`                          | Show the keys on the status line                  |
| `q`, Ctrl-C                  | Quit                                              |

The mouse goes straight to the page: scroll with the trackpad, select text, and click links.
Hovering a link shows where it goes on the status line.

`o` pops the file out into an ordinary Peep window, scrolled to the section you were reading,
and brings Peep to the front. The pane stays open.

## Opening a file beside this pane

```text
peep rex open [--new | --replace] FILE
```

Opens FILE in a Rex pane beside the one you run it in. If a pane beside it already shows FILE,
that pane is reused. `--new` always makes a new pane; `--replace` shows FILE in a pane opened
earlier from this one, instead of adding another. Agents and scripts running in a pane can use it
to show you a document.

## Clicking Markdown in Rex

Rex opens a file path you click (in `ls` or `git status` output, say) in the file's default
app. With Peep as the default app for Markdown and **Settings > Reading > Open Markdown clicked
in Rex in a Rex pane** on, a Markdown file you click in Rex opens in a pane beside the one you
clicked, instead of a window. Every other way of opening a file (Finder, the Dock, `peep FILE`,
other apps) still opens a window.

## Setup

```text
peep rex setup [--dry-run]
```

Turns on **Open Markdown clicked in Rex in a Rex pane** and checks that Peep is the default app
for Markdown files. If it isn't, it points you to **Settings > General > Make Peep the Default
Markdown Viewer** (macOS asks you to confirm a change of default app, so setup doesn't make it
for you). It prints what it did; `--dry-run` prints what it would do and changes nothing.

## Doctor

```text
peep rex doctor
```

Checks what panes need, one line each: `ok`, `warn`, or `FAIL`, with how to fix each failure.
It exits with status 1 if any check fails. Run it in a Rex pane. It checks:

- that it runs in a Rex pane (a warning elsewhere, not a failure);
- that `rex` is found (`REX_BIN_DIR`, then `PATH`), and its version;
- that the Rex server answers (`rex whoami`), and that it's on this Mac;
- that Peep.app is found;
- that Peep is the default app for Markdown files;
- that **Open Markdown clicked in Rex in a Rex pane** is on;
- that Peep.app's pane socket answers (Peep not running is fine: `peep rex view` starts it);
- that Rex is running on this Mac.

## Troubleshooting

**The pane says why the page isn't shown.** When Peep's window can't cover the pane, the pane
shows the reason: another Rex tab is active, another pane is zoomed, the pane's floating layer
is minimized, the pane's Rex window isn't on screen, or no Rex window on this Mac shows the pane.
Peep shows the page again as soon as it can.

**"Peep can't tell which Rex window shows this pane."** With more than one Rex window open,
Peep learns which window shows which session by watching the window you work in. Click in the
pane's Rex window and the page appears.

**The page is a little off the pane.** Peep works out where a pane's body is from Rex's window
and its layout preferences (pane density, headers, tab style, sidebar). If a Rex version
changes its layout, you can correct Peep's numbers, in points, with the `PeepRexInsets`
dictionary in Peep's defaults. Its keys are `top`, `left`, `right`, `bottom` (the tiled area's
edges in the window), `gap` (between two panes), `header` (a pane's header), and `radius` (a
pane's corner radius); a key you leave out keeps Peep's value. For example:

```text
defaults write now.peep.Peep PeepRexInsets -dict top 50 header 30
```

Restart Peep after changing it. `defaults delete now.peep.Peep PeepRexInsets` goes back to
Peep's numbers.

**Nothing happens, or the pane says Peep didn't answer.** Run `peep rex doctor`. Quitting Peep
and running `peep rex view` again starts a fresh copy; a pane's page is gone when Peep quits,
and its pane shows its own screen until you quit and rerun it.

## Security

A page in a pane is shown with the same protections as a Peep window: page JavaScript off, raw
HTML sanitized, a strict Content-Security-Policy, remote images blocked, and local images only
from inside the document's folder or repository. Links follow the same rules as in a window.

`peep rex view` talks to Peep.app over a Unix socket in `~/Library/Application Support/Peep/Panes`:
the folder is readable only by you, the socket only by you, and Peep refuses a connection from
any other user. Every message is size-limited and checked on both sides. Peep runs only Rex's
own `rex` command, to read the pane's layout, and passes it nothing from a document.
