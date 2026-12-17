# Noty

Sticky notes that live at the edge of your screen. A native macOS app in Swift,
SwiftUI and AppKit.

No dock icon, no window to manage. Slide the pointer to the right edge and the
deck fans out.

**[noty-sepia.vercel.app](https://noty-sepia.vercel.app)** ·
**[Download the latest DMG](https://github.com/aimen08/noty/releases/latest/download/Noty.dmg)**

Or with [Homebrew](https://brew.sh):

```sh
brew tap aimen08/noty https://github.com/aimen08/noty
brew trust aimen08/noty      # Homebrew 7+ asks you to trust a third-party tap
brew install --cask noty
```

The cask picks the Apple Silicon or Intel build for you, and updates after that
arrive in-app. The app is ad-hoc signed, so the first launch needs a
right-click → Open.

![Noty in use: the deck fans out from the screen edge, a checklist is pulled open, two tasks are ticked off, and the note is dismissed by clicking away](demo.gif)

| At rest | Fanned | A note pulled open |
|---|---|---|
| ![The deck at rest: a thin pill of coloured dashes on the screen edge](screenshots/rest.png) | ![The deck fanned into shingled paper tabs](screenshots/fan.png) | ![A note pulled clear of the deck, carrying its tab down the left side](screenshots/open.png) |

## Three states, one movement

| State | What you see | Trigger |
|---|---|---|
| **Rest** | A 12 pt pill on the screen edge — one coloured dash per note | idle |
| **Fan** | Notes shingle down the edge 45 ms apart as vertical tabs, each keeping its colour and carrying its label vertically — CJK and emoji glyphs stay upright | pointer enters the pill |
| **Expanded** | The note slides clear of the deck at full size, level with its own tab, which stays visible behind it | click a tab |

The deck shows **five notes at a time** and puts the rest behind a `+N` tab, which
opens the full list in a scrolling deck. Settings → Deck → *Visible tabs* raises
that to as many as twelve; on a screen too short to hold them, the extra tabs
fold into `+N` instead of running off the edge. A `+` button sits in the bottom corner
while the deck is open.

Tabs **shingle**: each one is full height but sits only a strip below the one
before, lapping over it like a roof tile. That is what keeps the deck to roughly
half the screen height instead of running its full length. The strip is sized to
the longest title currently on the deck, so labels read in full and ellipsise
cleanly rather than being clipped mid-word.

The fan is only 56 pt wide, so the deck covers almost none of what is behind it.

### Two deck styles

Right-click the pill → **Deck style**:

| | |
|---|---|
| **Labelled tabs** | Full-size tabs carrying their titles — the default |
| **Colour chips** | Colour only, no labels; the deck shrinks to a row of chips |

The open note carries its own tab along as a left gutter, separated by a dashed
rule, so it reads as growing out of the deck rather than floating beside it.

**Deck size** scales every metric off one multiplier — tab width, the lap between
tabs, the label type, the chips and the resting pill — so the deck grows without
drifting out of proportion with itself. Settings → Deck → *Size* (70–180%), or
right-click the pill → *Deck size* for the four presets.

**Keep deck open** makes the fan the resting state instead of the pill, so the
tabs and their labels stay on the edge without being hovered first. Off by
default; notes still open, close and idle away exactly as before.

## Automation

Noty registers the `noty://` URL scheme, so Shortcuts, Raycast, Alfred or a
terminal can talk to it:

```sh
open "noty://new?text=Buy%20milk"   # create a note with this text
open "noty://capture"               # open the quick-capture box
open "noty://all"                   # the All Notes window
open "noty://board"                 # spread active notes on the note wall
open "noty://trash"                 # persistent Trash
open "noty://settings"              # Settings
```

The text only ever becomes note content — nothing in a URL is executed.

## Shortcuts

All of these can be rebound in Settings (`⌘,`). Global ones are registered
through the Carbon hotkey API, so **no
Accessibility permission is required**:

| | |
|---|---|
| `⌥⌘N` | new note (opens it straight away) |
| `⇧⌘Space` | quick capture — jot without opening the editor |
| `⌥⌘A` | All Notes |
| `⌥⌘L` | the Archive window |

Inside a note:

| | |
|---|---|
| `Esc` | close the note, back to the tabs (or dismiss the find bar) |
| `⌘F` | find in note |
| `⌘.` | cycle its colour |
| `⌘T` | turn the current line into a task, or strip the checkbox off |
| `⌘⌫` | move to Trash, with ten seconds for immediate undo |
| `⇧⌘A` | archive the note you are looking at |
| — | every shortcut here can be rebound in Settings |
| `⌘P` | pin the note so it stays open |
| `⌃+` / `⌃-` | bigger / smaller note text |

Standard editing (`⌘C` / `⌘V` / `⌘Z` / `⌘A`) works everywhere — the app builds a
main menu at launch purely so those key equivalents dispatch, even though an
accessory app draws no menu bar.

## Text formatting

Formatting is Markdown. Select text and press `⌘B` for **bold**, `⌘I` for
*italic*, `⇧⌘X` for ~~strikethrough~~ or `⇧⌘H` to highlight — Noty wraps it in
`**`, `*`, `~~` or `==`, and the same key unwraps it again. Across several lines each line is wrapped
on its own, after its list, task or heading marker, so lists stay lists. With
nothing selected you get an empty pair with the cursor inside. All Notes and
the note wall also have a formatting bar. Because the markers are the text,
a formatted note reads the same in the synced `.md` files, on a phone and in
older versions of Noty. Import uses `⇧⌘I`.

A long list item wraps under its own text, not under its bullet, number or
checkbox.

Code goes between fences — ` ``` ` on a line of its own, optionally followed by
the language (` ```python `), and ` ``` ` again to close. The block is set in
monospace on a panel of its own, Markdown inside it is left alone, and code in
Swift, Python, JavaScript/TypeScript, shell, Go, Rust, C/C++/Objective-C, Java,
Kotlin, C#, Ruby, PHP, SQL, HTML/XML, CSS, JSON, YAML and Dockerfiles gets its
keywords, strings, numbers and comments coloured. Other languages get the
common basics; a block with no language is left uncoloured. The fences are
ordinary text, so the note stays plain Markdown everywhere else.

The system emoji picker (`⌃⌘Space`) and input-method candidate windows are
treated as part of editing: choosing a character keeps the edge note open.
Clicking an unrelated application still dismisses an unpinned note.

## Checkbox tasks

Any line can be a task. `⌘T` (or the checklist button in a note's header) puts a
checkbox on the current line; **click the box to tick it off** and the line is
struck through and dimmed. Return carries the list on to the next task, and
Return on an empty task ends the list.

Tasks live inline in the note body as `☐` / `☑` prefixes, so a note stays plain
text. Markdown export writes them as standard `- [ ]` / `- [x]` task syntax and
import reads that back. All Notes shows a `done/total` count per note.

## Images

Paste (`⌘V` with an image on the clipboard), drag an image file in, or
right-click → **Insert Image…**. The picture renders inline at full width by
default; underneath it the body keeps a one-line token,
`![image](noty-img://<UUID>)`. Unlike the other markdown markers the token
never surfaces — clicking the image selects it, arrow keys cross it like a
single character, and deleting at it removes the whole image (and its line)
in one undoable step.

Click an image to select it — a white-and-accent frame with corner and edge
grips outlines its exact bounds, and dragging a grip shows the live
`width × height` badge while the height follows the aspect ratio. Clicking or
typing anywhere else drops the selection. The width is written back into the
token — `![image|300](noty-img://…)` — so sizes survive restarts and
export/import.

Images live as files under `~/Library/Application Support/Noty/Images/` and
are deleted when the last note referencing them is permanently deleted from Trash. `.stickies`
export archives carry them as base64, so a round-trip keeps every picture.

## Everything else

- **Archived, not deleted.** Archiving pulls a note out of the deck but keeps it
  in All Notes → Archive, restorable at any time.
- **Quick capture** (`⇧⌘Space`) — a small floating box from anywhere: type,
  hit `↩`, and it becomes a note in the deck without opening the editor.
  `⇧↩` for a new line, `esc` to cancel, click away to dismiss. A row of
  chips picks the destination — a fresh note, or appended to the end of an
  existing one (`⌘1` for new, `⌘2`… for the tabs); the box's paper colour
  previews where the text will land.
- **Global Search** — a compact search box you can summon from any app. Give
  it a shortcut in Settings → Shortcuts (none is set by default, so it never
  takes a key another app uses). Search titles, text, projects and tags across
  active and archived notes; with an empty query, browse recently modified
  notes. Use ↑/↓ and Return, or click a result, to open its independent
  window; Esc dismisses the box. Unavailable combinations are flagged in
  Settings.
- **All Notes** (`⌥⌘A`) — search active and archived notes together, including
  titles, bodies, projects and tags. Switch to Active, Archive or Trash to narrow
  the search. Multiple search words must all match; project, tag and colour
  filters can be combined. Sort by deck order, last edit, creation date or title.
- **Projects and tags** — choose *Organize* to assign a project and comma-separated
  tags. A new project name creates a group; clearing it returns the note to
  *No project*. These fields survive restarts, `.stickies` backup and iCloud sync.
- **Batch organization** — Command-click, Shift-click or *Select all* in the
  library, then organize, recolour, archive, restore, export or move to Trash.
  Batch tagging can append to existing tags or replace them. *Merge* combines
  the selected content and tags into a new note and moves the originals to Trash.
- **Note wall** — *Spread notes* lays out the selected notes (or the filtered list
  when nothing is selected) as editable cards. Change card width to fit more
  columns and scroll for larger collections. The pill menu also opens a wall of
  active notes. Open individual cards as independent floating windows.
- **Trash** — deleted notes and their images stay recoverable across restarts
  for 30 days, then are deleted for good. Batch delete can be immediately undone
  as a group; after the toast disappears, restore from Trash. Permanent deletion
  requires confirmation and is only available for trashed notes. Restoring a
  note on one Mac brings it back on your other Macs too.
- **Bidirectional text** — each note can follow its content automatically or be
  forced left-to-right or right-to-left from the direction menu in its header.
  The choice also applies in the All Notes editor and survives archive exports.
- **Multi-display & relocation** — show the deck on all displays, only the main
  screen, or a specific monitor. Hold `⌥ Option` and drag the pill to dock it to
  any edge, height, or display. Displays are tracked by `CGDirectDisplayID`, so
  hot-plugging rebuilds the decks with graceful fallback.
- **Over full-screen apps** — right-click the pill → *Show over full-screen apps*.
  This raises the panel to `.statusBar` level; `.floating` alone does not draw
  over a full-screen space.
- **Autosave** 250 ms after you stop typing, and again on close.
- **Settings** (`⌘,`, the cog under the deck's `+`, or right-click the pill) —
  five tabs. *Shortcuts* rebinds all twelve. *Deck* covers style, size, which
  display carries it, the edge, how far from it the pointer wakes the deck, and
  whether the tabs stay out. *Notes* has the face, text size, note size and
  Markdown. *Sync* mirrors notes into iCloud Drive (off by default). *Updates*
  shows the version, when it last checked, and checks now.
  Everything applies immediately.
- **Open on hover.** Off by default: turn it on and resting the pointer on a tab
  opens that note without a click.
- **Tab preview on hover.** Rest on any tab to peek at a flyout card showing its
  title, checklist progress and content snippet without opening the full note.
  Turning on open-on-hover replaces it — the note itself opens instead.
- **Markdown as you type.** `# headings`, `**bold**`, `*italic*`, `` `code` ``,
  `~~struck~~`, `==highlights==`, `> quotes`, `- bullets`, fenced code blocks
  and `[links](https://example.com)` are styled in place. Markers are hidden on every line but the one the caret is on,
  which shows them dimmed so they can still be edited — the stored text is
  exactly what you typed and exports unchanged.
- **⌘-click a link to open it.** A plain click still places the caret, since a
  note is a thing you edit first. Only `http`, `https` and `mailto` are ever
  made clickable; anything else is styled and inert, so an imported note can
  never turn into a launcher.
- **Drag to reorder.** Drag a tab up or down and the others step aside to show
  where it will land.
- **Pull a note anywhere.** Grab the open note by its tab-gutter and drag it
  off the deck — it becomes a floating sticky wherever you drop it, draggable
  by its header, across displays, and resizable from any edge or corner. It
  remembers the last floating size. Multiple notes can float at once, each with
  its own editor, position and size, and reopens where you last left it. An
  unpinned note you leave alone slides back to the deck after a minute; pin it,
  maximize it or take it full screen and it stays. Unpinned windows can be
  covered; pinned windows stay on top.
- **Prefer free-floating notes?** Settings → Notes → *Open notes as floating
  windows* makes every tab click (and `⌥⌘N`) open the note in its own window
  instead of beside the deck. Turn off *Slide idle floating notes back to the
  deck* to keep them where you put them until you close them.
  Floating notes never add a Dock icon — only full screen does, while it lasts.
  Opening a floating note again focuses its existing window. *Close all floating
  notes* returns them to the deck without deleting anything. Use the note wall
  for a non-overlapping, scrollable layout of a larger collection.
- **Maximize or full-screen any note.** Use the two window buttons in the deck,
  library, wall or floating note. Maximize fills the current display's usable
  area and toggles back to the previous size and position. Full screen opens
  that note in its own macOS Space; use `⌃⌘F`, the exit button or `Esc` to leave.
  Each note keeps its own window and editor. Closing a window saves the note
  and returns it to the deck. Full-screen sizes never replace the default size
  used for new floating notes.
- **Hide the deck completely.** Settings → Deck: nothing shows at rest — no
  pill, no dashes. The edge strip still wakes the tabs on hover. Off by
  default.
- **Hide the dashed edge line.** Settings → Deck → *Show the dashed edge line*:
  off, the dotted rule the tabs hang from (and the one along an open note's
  tab) is not drawn. On by default.
- **Keep Noty out of the Dock.** Noty only takes a Dock icon while Settings, All
  Notes or the note wall is open, so Cmd-Tab can find them. Turn off Settings →
  Deck → *Show Dock icon while a window is open* to never show one.
- **Pin a note to keep it open.** The pin in a note's header (or `⌘P`) stops it
  being dismissed by anything you did not aim at it — clicking away in another
  app, or leaving it idle. Esc and Close still close it. Pinned tabs carry a dot,
  and the pin is remembered.
- **Closing a note steps back to the deck.** Esc, Close, archiving or deleting
  leaves the tabs where they were; only moving away from the edge puts the deck
  back to sleep. Clicking in another app dismisses the whole thing.
- **Tidies itself away.** A fan left untouched collapses after 4 seconds; a note
  still attached to the deck closes after a minute idle. Floating windows stay open.
- **Export** — Markdown (one `.md` per note), plain text (one `.txt` per note),
  a single document, or a `.stickies` archive that preserves colours, archived
  state and dates. **Import** reads `.stickies` back, and will also take loose
  `.md` / `.txt` files.
- **Import deduplication** — repeated imports skip exact matches (title, body,
  project, tags and writing direction). Image content is compared across remapped
  image IDs. Different content under the same note ID is kept as a separate note;
  existing notes are never overwritten. Matches in Trash are skipped too.
  Ordinary Markdown/TXT exports are text documents, while `.stickies` is the
  format to use for preserving organization and embedded images.
- **Sync to iPhone and iPad through iCloud Drive.** Settings → Sync. Each note
  becomes one Markdown file in iCloud Drive with a small header carrying its
  colour, dates and identity; open the folder in Files on the phone and edit
  them in any Markdown editor. Edits travel both ways, new files written on the
  phone become notes, and deletions propagate. When both sides changed the newer
  edit wins and the other version is kept in `Noty/Conflicts/`, never discarded.
- Right-click the pill for the full menu: new note, windows, edge side, launch at
  login, export, import, quit.

### On the phone

Reading needs nothing: tap a file in **Files** and Quick Look renders the
Markdown. Editing needs an editor that writes **in place**, because sync reads
the file's own modification date to notice a change. [Taio][taio] is free and a
good starting point; [Runestone][runestone] (free), [Textastic][textastic] and
Obsidian (*Open folder as vault* → `iCloud Drive/Noty`) all edit in place too.

Avoid anything that takes a *copy* through an "Open in…" share sheet. Saving
then leaves a second file carrying the same `noty-id`, which is not what you
meant and not something Noty can make sense of. Opening the file from the
editor's own Files browser avoids this.

To write a note on the phone, make an ordinary `.md` file in the `Noty` folder —
no header, one line of text is enough. The Mac picks it up on its next pass,
generates an id, writes the header back, and the note joins the deck under the
filename you chose, titled by its first line. Tasks written as `- [ ]` / `- [x]`
become `☐` / `☑` on the deck and come back as Markdown. A first line of `---` is
safe; it is not mistaken for a header.

Two things worth knowing. The sync engine lives in the Mac app, so a file
written on the phone is picked up when the Mac is running, or next time it
starts. And `Noty/Conflicts/` is an archive of versions that lost a conflict —
it is there to be read and pruned by hand, and never syncs back.

[taio]: https://taio.app
[runestone]: https://runestone.app
[textastic]: https://www.textasticapp.com

## Your notes stay on your Mac

- Local SQLite database in `~/Library/Application Support/Noty/`.
- **Note bodies are encrypted with AES-GCM** (CryptoKit, 256-bit). Titles,
  colours and timestamps stay in plaintext so lists render without unsealing
  every row.
- **Back up `note.key` with the database.** It sits beside `notes.db` and is the
  only thing that unlocks it. If it ever goes missing, Noty never makes a new
  one over your notes: it offers to *Locate note.key…* (checked against your
  notes before it is used) or to *Start with an empty deck*, which moves the
  locked notes into a dated `Locked notes` folder rather than deleting them.
  With iCloud sync on, the synced copies come back on their own.
- No account, no server, no analytics, no telemetry, no tracking SDKs.
- **One network request, ever:** Sparkle fetches the appcast to see whether a
  newer version exists. Nothing about your notes is sent — it is a plain GET of
  a public XML file. Turn it off with *Check automatically* in the pill's menu,
  and it never fires again.
- **iCloud sync is off until you switch it on.** With it off, none of the above
  changes: nothing is written outside `~/Library/Application Support/Noty/`.
  Switched on (Settings → Sync), Noty mirrors each note into
  `~/Library/Mobile Documents/com~apple~CloudDocs/Noty/` as a plain Markdown
  file so it can be read on an iPhone or iPad. **Those files are not encrypted** —
  they cannot be, or nothing on the phone could open them. The SQLite database on
  this Mac stays AES-GCM encrypted either way. It uses the iCloud Drive folder
  macOS already syncs; there is no Noty server, no account and no third party.
- No Accessibility permission, no Screen Recording, no system permissions.

Verify it yourself:

```sh
sqlite3 ~/Library/Application\ Support/Noty/notes.db "SELECT hex(substr(body,1,24)) FROM notes;"
strings ~/Library/Application\ Support/Noty/notes.db | grep "some text from a note body"   # finds nothing
```

## Build

Requires the Swift toolchain from Command Line Tools (**Xcode is not needed**)
and macOS 15+. A local release build produces a universal app; releases ship
one DMG per architecture instead — `Noty.dmg` for Apple Silicon and
`Noty-intel.dmg` for Intel, each a third smaller than a universal image, with
its own Sparkle feed (`appcast.xml` / `appcast-intel.xml`) baked into the build
so updates stay on the right architecture.

```sh
./scripts/fetch-sparkle.sh   # once — pulls the Sparkle binary framework
./build.sh                   # release build → build/Noty.app
./build.sh debug             # fast, unoptimised
./build.sh release run       # build, then relaunch
./scripts/test-editor.sh     # focused editor range/style/input regression checks
open build/Noty.app
```

`build.sh` drives `swiftc` directly over `Sources/*.swift` for both supported
architectures, combines the resulting binaries with `lipo`, assembles the
`.app` bundle around `Info.plist`, embeds Sparkle, and signs it.

Sparkle is optional. Without `Sparkle/Sparkle.framework` the app still builds —
`Updater.swift` compiles to a stub and the update menu says so.

For isolated development, set `NOTY_DATA_DIR` to a disposable directory before
launching the executable. Notes, images and sync index use that directory,
preferences use a separate suite, and the cloud folder is redirected to its
`Cloud/Noty` child. The regression test script sets this automatically so image
cleanup and persistence tests cannot touch the user's regular Noty data.

### Branches

`dev` is where work lands — every pull request targets it, and CI builds it.
`main` is the release branch: **merging `dev` into `main` is what cuts a
release**, so nothing reaches `main` until it has been tried.

### Releasing

```sh
git checkout main && git merge --no-ff dev -m "release: 1.2.0"
git push origin main
```

That fires `.github/workflows/release.yml`, which builds the app, packages a
DMG, signs it with the EdDSA key, writes `appcast.xml`, publishes a GitHub
Release and commits the appcast so installed copies can see the update.

The version comes from **`release: X.Y.Z`** anywhere in the merge commit
message. Leave it out and the patch is bumped from the newest tag, which is
what a hotfix wants. A version that is already tagged is a no-op, so re-running
the job is safe.

Release notes are written by `scripts/make-release-notes.sh` from the pull
requests the release actually contains — matched by whether their merge commit
is reachable, not by date, since work merged into `dev` sits unreleased until
`dev` lands. Every one of them is listed with a link and its author, on the
release page and in the Sparkle update dialog. Run it yourself to see what the
next release will say:

```sh
VERSION=1.2.0 ./scripts/make-release-notes.sh
```

Work that ships without a pull request of its own being merged — a cherry-pick,
or a branch only part of which was taken — is credited with a trailer on the
commit that takes it, which the same script turns into a **Thanks** section:

```
Thanks-to: @handle — what it was for
```

Documentation, the site, the media and the appcast are excluded from the
trigger, so a README push to `main` never cuts a release. `workflow_dispatch`
with a version is the manual escape hatch.

It needs one repository secret, **`SPARKLE_PRIVATE_KEY`** — the contents of the
key `scripts/fetch-sparkle.sh`'s toolchain generated. The matching public key is
already in `Info.plist` as `SUPublicEDKey`; an update signed by any other key is
refused by the installed app.

To build a DMG by hand:

```sh
./build.sh release && ./scripts/make-dmg.sh 1.0.1
```

**Signing note.** Sparkle ships signed by its own team, and dyld refuses to load
a framework whose Team ID differs from the process — so `build.sh` re-signs the
framework (innermost bundle first) with the same identity as the app. Set
`CODESIGN_IDENTITY` to use a Developer ID instead of an ad-hoc signature.

## Layout

```
Sources/
  Main.swift            @main entry point; NSApplication, accessory policy
  AppDelegate.swift     wiring, actions, main menu
  Core.swift            Paths, AES-GCM Crypto, colour palette, Note model
  Store.swift           SQLite (C API) — schema, load, upsert, delete
  NoteStore.swift       observable model; the single source of truth
  Settings.swift        UserDefaults prefs + launch-at-login
  HotKeys.swift         Carbon global shortcuts (no permissions)
  DeckPanel.swift       geometry, NSPanel subclass, tracking container
  DeckController.swift  one deck per display + the state machine
  DeckViews.swift       pill, fan, tabs, the 45 ms stagger
  NoteEditor.swift      NSTextView bridge, find, 250 ms autosave
  EditorStyleEngine.swift line-scoped Markdown styling, list hanging indents
  CodeBlocks.swift      fenced code blocks: scanner, highlighter, palette
  LibraryWindow.swift   All Notes / Archive
  NoteOrganization.swift Search scopes, filters, ordering and import fingerprints
  OrganizationSheet.swift Project and tag editing, including batch operations
  NoteBoardWindow.swift Scrollable wall of simultaneously editable note cards
  FloatingNotes.swift   Independent floating-window collection
  ExportImport.swift    md / txt / single file / .stickies
  NoteDocument.swift    the front-matter markdown form of a note
  CloudFolder.swift     the iCloud Drive folder: paths, names, coordinated I/O
  CloudSyncIndex.swift  what the last sync pass saw
  SyncPlan.swift        pure decision table: notes + files + index → actions
  CloudSync.swift       runs the actions, schedules the passes
  ImageStore.swift      on-disk image files, noty-img:// token helpers
  UndoToast.swift       the ten-second undo after a delete
```

Four details worth knowing if you touch the deck:

- A borderless `.nonactivatingPanel` returns `false` from `canBecomeKey`, so the
  expanded note silently refuses keystrokes unless it is overridden.
- Views default `acceptsFirstMouse` to `false`, so the first click on a tab is
  otherwise eaten to activate the panel instead of opening the note — which is
  the *normal* case, since you are always in another app when you reach for the deck.
- The shingle relies on **ZStack declaration order**, not `zIndex`. Adding an
  explicit `zIndex` per tab reordered neighbouring tabs and broke the lap.
- `rotationEffect` is a render transform, not a layout one: a rotated label still
  measures at its unrotated width, so anything sized around one has to be
  constrained and clipped separately or it bleeds across the note.

Set `NOTY_DEBUG_DECK=1` in the environment to trace deck state transitions on stderr.

## Differences from the original

- **Not sandboxed**, so data lives in `~/Library/Application Support/Noty/`
  rather than `~/Library/Containers/`. Sandboxing needs a provisioning profile,
  which needs Xcode and a developer account.
- Sync goes through the iCloud Drive **folder**, not CloudKit. CloudKit needs the
  `com.apple.developer.icloud-container-identifiers` entitlement, which needs a
  provisioning profile, which needs Xcode and a paid developer account — the same
  wall that keeps the app unsandboxed. The folder is a plain path any
  non-sandboxed app may use, and macOS syncs it.
- The AES key is a `0600` file beside the database. The Keychain is the right
  home for it in a distributed build, but an ad-hoc signature changes on every
  rebuild, which makes the Keychain re-prompt or deny each time.
- `.stickies` here is Noty's own JSON archive format — the original's is opaque,
  so the two are not interchangeable. This one round-trips its own exports with
  full fidelity.
- No licensing, trial, or update machinery.
- Ad-hoc signed and not notarised, so Gatekeeper will want a right-click → Open
  the first time if the app is moved off this machine.

## Licence

MIT — see [LICENSE](LICENSE). Do what you like with it; keep the copyright
notice.

Noty bundles [Sparkle](https://github.com/sparkle-project/Sparkle) (also MIT)
for updates. Its notice is reproduced in
[licenses/THIRD-PARTY.txt](licenses/THIRD-PARTY.txt) and copied into
`Noty.app/Contents/Resources/`, so it travels with every DMG as its licence
requires.
