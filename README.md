# Peep

A fast, native Markdown viewer for macOS, with a command-line companion.

```sh
peep README.md
echo '# Markdown' | peep
peep --html README.md > README.html
```

- `hsl(212, 92%, 45%)`
- `#0969DA`

> **Status:** early development. Website: [peep.now](https://peep.now). See
> [docs/VISION.md](docs/VISION.md) and [docs/ROADMAP.md](docs/ROADMAP.md).

## Install

With [Homebrew](https://brew.sh):

```sh
brew install --cask itspriddle/brews/peep
```

The cask installs Peep.app and puts the `peep` command, its man page, and zsh, bash, and fish
completions in Homebrew's folders, so there is nothing else to set up. Peep updates itself;
`brew upgrade` leaves it to do so. `brew uninstall --cask peep` removes the app and those links;
add `--zap` to also remove its settings, caches, and the Themes folder (your custom themes).

Or download `Peep-X.Y.Z.dmg` from the
[latest release](https://github.com/itspriddle/peep/releases/latest), open it, and drag Peep to
Applications. Then see [Command line tool](#command-line-tool) to put `peep` on your `PATH`.

Peep needs macOS 15 or later.

## Themes

Peep ships GitHub, Document, and Serif themes, and any CSS file in
`~/Library/Application Support/Peep/Themes` is a theme too. See the
[theme authoring guide](docs/THEMES.md).

## Markdown flavors

Documents render as GitHub Flavored Markdown by default: tables, task lists, strikethrough,
autolinks, footnotes, emoji shortcodes, and GitHub alerts (`> [!NOTE]`). Settings > Markdown
switches the default to strict CommonMark, shows frontmatter as a table, and turns on wiki
links (`[[Page]]`). Open windows update right away.

## Diagrams

` ```geojson ` and ` ```topojson ` code blocks are drawn as maps, as on GitHub: the shapes only,
with no map tiles (Peep loads nothing from the network). ` ```stl ` blocks (ASCII STL) are drawn
as 3D models, shaded and seen from a fixed angle above the front right, without GitHub's
interactive viewer. Both are static SVG, so they look the same in a window, in `peep --html`, in
Copy as HTML, and in Quick Look. A block that isn't valid, or is too big to draw (1 MB, or
50,000 STL facets), stays a code block. Settings > Markdown > Render diagrams, or
`peep --no-diagrams`, turns them off.

## Per-document settings

A document can choose how it is shown with a `peep:` mapping in its YAML frontmatter:

```yaml
---
peep:
  flavor: commonmark   # or gfm (the default)
  theme: serif         # a bundled id, or custom:<file name>
  wikilinks: true      # [[Page]] links
---
```

- `flavor` is applied before the body is parsed, in the app and in `peep --html`. An unknown
  flavor is ignored, and the document renders with the default. `peep --flavor` beats it.
- `theme` beats the default theme from Settings, but a theme you pick for the window in View >
  Theme beats it (View > Theme > Document's Theme goes back). See the
  [theme guide](docs/THEMES.md#choosing-a-theme-per-document).
- `wikilinks` turns `[[Page]]` links on or off for that document, whatever Settings > Markdown
  says. `[[Page Name]]` opens `Page-Name.md` (or `Page Name.md`, any case), looked for in the
  document's folder, then anywhere in its repository (or folder).
- **What a document can't do:** these are the only keys. A document is untrusted input, so it
  can only choose among presentation options. It can't turn on the custom preprocessor or processor, turn
  off HTML sanitizing, load remote images, or change any other safety setting. Other keys and
  values of the wrong type are ignored (and reported to the renderer, never shown as an error).
- Only YAML frontmatter (`---`) is read. TOML frontmatter (`+++`) is detected and hidden but not
  parsed, so `[peep]` in TOML has no effect.

## Custom preprocessor

Peep can run a program of your choice on every document before rendering it, for formats or
conventions it doesn't know. It is off by default. Turn it on in Settings > Programs > Custom
preprocessor: choose the program with Choose... and add any arguments, one per field.

- The program gets the document on standard input and writes Markdown to standard output; exit
  status 0 means success. The document's path is in `PEEP_DOCUMENT_PATH`, and it runs in the
  document's folder with a minimal environment. Arguments are passed as given, with no shell.
- It runs as you, with your access to files, on every document you open. Only use a program you
  trust. A document can't turn it on or change it.
- It has 5 seconds and 10 MB of output. If it fails, the window shows the document without it
  and a bar with the reason; Show Details has what the program wrote to standard error.
- If macOS won't start it ("Operation not permitted"), the file may be quarantined, for example
  a script you downloaded. If you trust it, `xattr -d com.apple.quarantine /path/to/script`
  clears that.
- It runs again on every live reload, and open windows update when you change it in Settings.
- On the command line it runs only when you ask, never from the app's setting:
  `peep --html --preprocessor ~/bin/expand --preprocessor-arg --strict notes.md`. The path is
  a file (relative to the current folder), never looked up on `PATH`; repeat
  `--preprocessor-arg` for each argument. Standard input runs it in `/` with no
  `PEEP_DOCUMENT_PATH`. The limits are the app's. If it fails, Peep prints the reason and what it
  wrote to standard error, prints no HTML, and exits 70. Ctrl-C stops it (and anything it
  started) before Peep exits.

## Custom processor

Peep can also hand rendering to another Markdown renderer, such as pandoc, markdown-it, or
comrak, and show its HTML in the Peep window, with your theme, the outline, and live reload. It
is off by default. Turn it on in Settings > Programs > Custom processor, the same way as the
preprocessor.

- The program gets the Markdown after the frontmatter on standard input and writes HTML (a
  fragment, not a whole page) to standard output. Peep still reads the frontmatter: its `title`
  and `peep.theme` apply, and Settings can show it as a table. It runs after the custom
  preprocessor when both are on, with the same environment, limits, and trust: it runs as you, on
  every document you open, so only use a program you trust.
- Its HTML is always sanitized, like raw HTML in a document, with class names, task-list
  checkboxes, and its own heading ids also kept. Scripts, styles, and remote content are removed
  or blocked as usual.
- Peep's own Markdown features don't apply to its output: flavors, GitHub alerts, wiki links,
  emoji shortcodes, and code highlighting. The outline lists its headings, but doesn't follow
  your place in the document.
- If it fails, the window shows the document as Peep renders it, with a bar giving the reason.
- On the command line: `peep --html --processor /opt/homebrew/bin/pandoc --processor-arg -f
  --processor-arg gfm notes.md`. The rules are `--preprocessor`'s: a file path, only when you ask,
  and exit status 70 with the reason if it fails.

## Command line

`peep FILE...` opens files in the app that contains the `peep` command (launching it if needed),
like opening them from Finder; a file that is already open comes forward. Every path is checked
first, so a missing or unreadable file opens nothing. `peep --theme serif FILE` opens the window
in that theme, as if picked from View > Theme. `peep --wait FILE...` returns only once you've closed
the windows it opened (a file that was already open counts too), or the app quits; Ctrl-C stops
waiting and leaves the windows open. With no FILE (or `-`), it reads Markdown from standard
input.

```sh
peep README.md docs/guide.md               # open both in the app
peep --theme serif notes.md                # in the Serif theme
git show HEAD:README.md | peep --wait      # a window for standard input; returns once it closes
```

These flags render HTML instead:

```sh
peep --html README.md > README.html        # a complete page: CSS inline, no external resources
peep -o README.html README.md              # the same page written to a file
peep --fragment intro.md usage.md > body.html   # body HTML only, for embedding
peep --html --no-diagrams map.md > map.html     # geojson, topojson, and stl blocks stay code
```

- `--html` prints one complete page per run. It is already standalone: styles are inline and a
  Content-Security-Policy blocks scripts and remote loads.
- `--fragment` prints only the rendered body (no `<html>`, `<head>`, or CSS). Several inputs
  print one after another; only fragments can share an output.
- `-o FILE` / `--output FILE` writes to FILE instead of standard output (`-o -` is standard
  output). It replaces FILE atomically, takes one input, and refuses to overwrite an input file.
- With no FILE and a terminal on standard input, Peep prints usage instead of waiting for input.
- `cmd | peep` opens standard input in a new window titled from its first heading (or "Standard
  Input"), leaving no file behind. It reads to the end (no live streaming) and takes up to
  10 MB; empty input opens nothing. The window has no folder, so relative images don't load.
  `-` reads standard input along with files: `peep notes.md -`. With `--wait`,
  `git show HEAD:README.md | peep --wait` returns once the window closes.
- `--theme NAME` picks the page's theme: `github`, `document`, `serif`, or `custom:<file name>`
  from the Themes folder (`~/Library/Application Support/Peep/Themes`, or `PEEP_THEMES_FOLDER`).
  `--flavor NAME` picks the syntax: `gfm` or `commonmark` (HTML output only: windows follow
  Settings > Markdown and `peep.flavor`). **A flag beats the document's
  `peep:` frontmatter, which beats the default** (GitHub, GFM), as a View > Theme pick does in
  the app. An unknown name is a usage error; a custom theme that is missing (66) or fails its
  checks (65) is an error with the reason. Without `--theme`, the document's `peep.theme`
  (bundled or custom) picks the theme, falling back to GitHub silently.
- `--list-themes` and `--list-flavors` print one `id<TAB>name` line each (custom theme files
  that don't load are reported on standard error).
- Rendering flags: `--frontmatter table` shows frontmatter before the body (hidden by default);
  `--wiki-links` / `--no-wiki-links` turn `[[wiki links]]` on or off, beating the document's
  `peep.wikilinks`; `--color-swatches` shows a swatch after inline code that is a color
  (`` `#0969DA` ``, `` `rgb(9, 105, 218)` ``, `` `hsl(212, 92%, 45%)` ``), as GitHub does in
  comments; `--source-lines` adds `data-source-line` attributes; `--no-highlight`,
  `--no-diagrams` (maps and models), and `--no-heading-anchors` turn those off; `--block-remote-images` replaces remote images with a
  placeholder (they're kept by default, as on GitHub). Raw HTML is always sanitized; there is no
  flag to turn that off. The CLI ignores the app's Settings: output depends only on the flags
  and the file.
- For a FILE, wiki links resolve from its folder and then its repository (or folder), and
  root-relative links (`/docs/x.png`) resolve against that root as absolute paths, as in the
  app. Links to other pages stay `.md`. Standard input has no folder, so page links show as
  missing.
- Frontmatter `peep:` keys Peep ignored are reported on standard error as warnings
  (`peep: notes.md: warning: peep.sanitize isn't a setting a document can change ...`);
  `--verbose` also reports the flavor and wiki link setting used and where each came from.
- Errors are one line on standard error, such as `peep: notes.md: No such file or directory`.

| Exit status | Meaning |
| --- | --- |
| 0 | Success |
| 64 | Usage error: bad flags, several pages to one output, `--output` naming an input, or no FILE while standard input is a terminal |
| 65 | An input isn't valid UTF-8, standard input is over 10 MB for a window, or the `--theme` file isn't a valid theme |
| 66 | An input file is missing or unreadable, standard input for a window is empty, or the `--theme` file is missing |
| 69 | The app couldn't be opened |
| 70 | The `--preprocessor` or `--processor` program couldn't run or failed |
| 73 | The `--output` file couldn't be written |
| 74 | Writing to standard output failed |

## Rex panes

In [Rex](https://www.superlogical.com/rex), the terminal multiplexer, Peep can show a rendered
file in a pane, beside your shell or editor. Peep lays its page over the pane, with the pane's
colors (or `--theme`), live reload, links, find, and zoom; the keys you type in the pane drive
it, the mouse goes straight to the page, and Rex stays the active app. `o` pops the file out to
a Peep window at the same place. Rex and Peep must be on the same Mac. Run these in a Rex pane:

```text
peep rex view README.md     # show README.md in this pane (q quits, ? shows the keys)
peep rex open notes.md      # show notes.md in a pane beside this one
peep rex setup              # open Markdown clicked in Rex in a pane beside it
peep rex doctor             # check what panes need
```

See [Peep in Rex panes](docs/REX.md) for the keys, setup, and troubleshooting.

## Command line tool

The `peep` command ships inside the app. To put it on your `PATH`, choose Peep > Install Command
Line Tool…, pick a folder, and click Install. Peep adds a link named `peep` to the command in the
copy of Peep you are running (the alert names it, which matters if you have several copies).

- `~/.local/bin` needs no password, but your shell may not look there. If `peep` isn't found in a
  new terminal window, add `export PATH="$HOME/.local/bin:$PATH"` to your shell's startup file
  (`~/.zshrc` for zsh). Peep suggests this folder when your login shell already has it on `PATH`.
- `/usr/local/bin` is on every `PATH` but asks for an administrator's password.
- Peep never replaces or removes anything that isn't its own link. If a file, a folder, or a link
  to another program is already named `peep` there, it tells you what it found and stops.
- If you move or rename Peep.app, the link breaks; the menu item becomes Repair Command Line
  Tool…, which points the link at the copy you are running.
- When it is installed, the item is Uninstall Command Line Tool…, which removes the link (and
  only the link). You can also delete it yourself: `rm ~/.local/bin/peep` or
  `sudo rm /usr/local/bin/peep`.
- If you installed Peep with Homebrew, the cask already linked `peep`, and the item is Command
  Line Tool Installed by Homebrew…, which only says so: Homebrew adds and removes that link.

### Man page

Install Command Line Tool also links the man page beside the command, at
`~/.local/share/man/man1/peep.1` or `/usr/local/share/man/man1/peep.1` (one password prompt
covers both), so `man peep` works with no `MANPATH` changes. A page that isn't Peep's is left
alone, and uninstalling removes Peep's link with the command's. The page itself is
`Peep.app/Contents/Resources/man/man1/peep.1`: `man /Applications/Peep.app/Contents/Resources/man/man1/peep.1`
reads it without installing anything.

### Shell completions

The app carries completion scripts for zsh, bash, and fish in
`Peep.app/Contents/Resources/completions`. They complete every flag, file names, `--flavor`, and
`--theme` ids, including custom themes (read from the Themes folder each time you press Tab, so
a new theme completes without regenerating anything). They call `peep` itself, so install the
command first. Linking to the scripts in the app keeps them current when Peep updates:

```sh
completions=/Applications/Peep.app/Contents/Resources/completions

# zsh: a folder on fpath; in ~/.zshrc, add `fpath=(~/.zfunc $fpath)` above `compinit`
mkdir -p ~/.zfunc && ln -sf "$completions/_peep" ~/.zfunc/_peep

# bash (with bash-completion installed)
mkdir -p ~/.local/share/bash-completion/completions
ln -sf "$completions/peep.bash" ~/.local/share/bash-completion/completions/peep

# fish
mkdir -p ~/.config/fish/completions && ln -sf "$completions/peep.fish" ~/.config/fish/completions/peep.fish
```

`peep --generate-completion-script zsh` (or `bash`, `fish`) prints the same script. In bash, `:`
splits words, so complete a custom theme from its start (`--theme cu<Tab>`), not after
`custom:`.

## Requirements

- macOS 15 or later
- Xcode 26+ (Swift 6) to build from source

## Building

```sh
make bootstrap     # brew install xcodegen swiftlint
make generate      # create Peep.xcodeproj from project.yml (the project file is not committed)
open Peep.xcodeproj
```

Signed local builds: copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your
`DEVELOPMENT_TEAM`. Without it, build unsigned with `make build SIGN=0`.

| Command            | What it does                               |
| ------------------ | ------------------------------------------ |
| `make build`       | Build the app and embedded CLI             |
| `make cli-docs`    | Generate the man page and completions into `build/cli-docs` |
| `make test`        | Run core (`swift test`) and app test suites |
| `make lint`        | SwiftLint + swift-format lint (strict)     |
| `make format`      | Auto-format sources                        |

## Project layout

| Path               | Contents                                                          |
| ------------------ | ----------------------------------------------------------------- |
| `Sources/PeepCore` | Rendering engine (Swift package, UI-free, fully unit-tested)      |
| `App`              | SwiftUI macOS app                                                 |
| `CLI`              | `peep` command-line tool, embedded in `Peep.app/Contents/Helpers` |
| `project.yml`      | XcodeGen spec for the app, CLI, and app tests                     |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately: [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). Third-party notices are in [Acknowledgements](Acknowledgements/Acknowledgements.json)
and in the app's About panel.
