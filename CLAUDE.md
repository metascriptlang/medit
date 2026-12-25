# medic

A code editor on Neon + Void. Workspace rules: `~/metascript/CLAUDE.md`; style:
`~/metascript/docs/CODE-STYLE.md`.

The repository is public (`github.com/metascriptlang/medit`). Tracked text, commit messages
included, names no editor or project medic took a design from, because a reader of a public
repository takes a named source as copied code: describe the behaviour itself, and keep design
sources and their `file:line` anchors in the arc card under `~/metascript/.wt/`. Vendored
dependencies with their licences and medic's own stack (Neon, Void, Ion, recompiler) are named as
usual.

## Layers

- `src/text`, `src/model`, `src/input`, `src/view`, `src/commands` are headless: they import nothing
  from Neon, Void or Ion, so the core runs and tests on every target and a vim layer, LSP or remote
  host can drive it later. Only `src/app` touches Neon.
- `src/model` groups import one way: `core` and `lists` import no other group, `editing` and
  `navigation` build on `core`, `assist` on `core`, `editing` and `lists`, `workspace` on `core`,
  `lists`, `navigation` and `editing`. `src/commands` names each command over the model and
  reaches the app only through its `Context`; its tests build the table from the files they need,
  so test imports stay one way too.
- A file holds up to about 400 code lines, tests not counted; 400-600 needs a reason, such as one
  cohesive data structure, and above 600 it is split. Generated files are exempt.
- Tests sit inline, `when (testBuild) { import ...; test "<the behaviour, as a sentence>" { ... } }`.
  A command table is tested through a recording `Context` (`src/commands/testing.ms`), and every
  component file has at least one mount test on Neon's mock host.
- Every document change goes through one choke point (the document's splice), which returns the
  inverse edit, bumps the version and maps anchors. Undo, the edit log and later
  LSP sync hang off it; a second write path desynchronises all three.
- A document owns its undo steps, the step it was saved at and its one open transaction
  (`src/model/core/history.ms`); an `Editor` is one view of it, with its own cursors, and a document
  may have several. Undo in any of them takes back the document's newest edit and puts the cursors
  where the edit was made, so its pane shows what changed. An edit made away from its editor's cursors
  (`awayFromCursors`: a reload, a rename, a format, a save's clean-up) has no such place, so undoing it in
  another editor leaves that one's cursors on their text. When a transaction ends, the other editors move
  their cursors by its own edits, because the edit log keeps only `LOG_SIZE` of them, and then every
  editor's watchers run.
- Keep a place in the text from one call to the next as an anchor, or as an offset with the version it
  was read at (`placed`, `offsetSince`), never as a bare offset or line, because another view, the disk
  or a server may edit in between. A pane's scroll is the anchor of its top row, so the text on screen
  stays put when lines come in above. A pane releases its anchors when it closes: the document outlives it.
- Offsets are UTF-8 bytes. MetaScript's UTF-16 string calls (`length`, `slice`, `charCodeAt`)
  walk the string on non-ASCII text, while the byte tier (`byteAt`, `byteSlice`, `byteLength`) does
  not, so the rope and every model API index by byte; UTF-16, which LSP speaks, is converted at
  that edge, within a line. Grapheme boundaries are computed for movement, never stored.
- The rope (`src/text/rope.ms`) is a persistent B-tree of UTF-8 leaves: an edit copies its path
  and shares the rest, so a kept root is a snapshot. Its hot paths use index loops, because a
  `for-of` over a node array measured twice as slow.
- Cluster and cell walks (`src/text/clusters.ms`) run over a line's bytes, read from the rope once:
  a frame of 40 wrapped lines took 3.6 ms through the rope's `byteAt` against 0.2 ms over line bytes
  (100 MB, release, 2026-10-20). Columns, wrap, drawing and clicks share that one width function.
- A per-frame cost is bounded by the viewport, never by the document size.
- The document holds LF only: `splice` turns inserted CRLF into LF, and `fileText` gives a file
  back CRLF when its first line break was CRLF. A lone CR stays and draws as ␍. A desktop save
  writes `<path>.medic-save` and renames it over the file, so a failed write leaves the file whole.
- Bracket matching (`src/model/editing/brackets.ms`) scans bytes within `BRACKET_REACH` of the caret and
  counts brackets inside strings and comments too; the syntax tree can tell them apart once it
  covers every language medic opens.
- `src/syntax` compiles vendored C: the tree-sitter runtime and recompiler's MetaScript grammar,
  versions in `vendor/SOURCES`.
  `sh scripts/vendorSyntax.sh` re-vendors both and regenerates `src/syntax/highlights.ms`. The C
  runtime does not evaluate query predicates, so `Syntax` evaluates `#any-of?`, `#lua-match?` and
  `#eq?` itself and refuses any other by name.
- Highlighting stops above `HIGHLIGHT_LIMIT` (`src/syntax/syntax.ms`) because parsing runs on the UI
  thread. `syntaxBench`, release, 2026-10-20: a first parse runs at about 10 MB/s; one keystroke's
  reparse took 15 ms at 454 KB of recompiler source and 43-54 ms at 0.9 MB, against 7 ms at 2 MB of
  generated code that parses without errors. The grammar leaves error nodes in recompiler source
  (`~/metascript/.inbox/compiler/2026-10-20-tree-sitter-grammar-behind-the-language.md`), and those
  make the reparse slow; once it parses them, the limit can rise to about 2 MB. Larger files need
  parsing off the UI thread.
- `src/lsp` speaks the language server protocol over a `Link` (bytes in and out), so the headless
  session runs the same over a desktop child process (`src/app/lsp/processLink.ms`) and a page's
  WebSocket (`socketLink.ms`). `src/model/core/language.ms` names the server of each file type.
  A server's positions name the document version they were computed on; `DocumentSync` keeps the last
  `KEPT_VERSIONS` texts sent and maps through the edits since, and drops a reply whose version
  it no longer holds.
- Every `DISK_POLL_MS` the app compares each open file's change stamp (desktop `changeStamp`, web
  the bridge's `POST /stamps`) with the one it read or saved. A file without unsaved edits
  reloads as one undo step; one with unsaved edits is marked in conflict, and its next save warns
  once before it overwrites; a deleted file stays open, unsaved. Polling costs a stat per open
  tab; a file watcher replaces it once that shows up in a frame.
- A rename or code action whose edit also reaches files that are not open opens them as tabs
  behind the active one and edits them there, unsaved, each with its own undo.
- Find in project (ctrl+shift+f, `src/model/workspace/projectSearch.ms`) searches the project's files on the
  UI thread, an open file's unsaved text in place of its disk text, up to `MAX_RESULT_HITS` matches
  in `MAX_RESULT_FILES` files. The web build has the bridge search the files on disk
  (`GET /search`, the same matching repeated in node; both run `projectSearchCases.json`) and searches
  its open files itself.
- A save trims trailing whitespace and ends the file with one newline, in one undo step, unless an
  `.editorconfig` section says otherwise. The desktop reads every `.editorconfig` from the file's
  directory up to the drive; the web build reads those under the bridge's `--root` only.

## Embedding

Another Neon app imports `src/app/index.ms` and nothing deeper. The index sits in `src/app` because
the pane draws with Neon, and its test keeps `App`, the pickers, the disk and every platform out of it.

```ms
import { NeonNode } from "../neon/src/render/node";
import { onCleanup } from "../neon/src/core/cleanup";
import { Clip, DEFAULT_LOOK, EmbeddedPane, Syntax, editorFor, syntaxFor } from "../medit/src/app/index";

export function SourcePane(path: string, text: string, clip: Clip): NeonNode {
	const editor = editorFor(path, text);
	const syntax = syntaxFor(path, editor.doc);
	const stop = editor.watchText((): void => { console.log(`${path}: version ${editor.doc.version()}`); });
	onCleanup((): void => {
		stop();
		if (syntax !== null) { (syntax as Syntax).close(); }
	});
	return <EmbeddedPane editor={editor} path={path} clip={clip} syntax={syntax} look={{ ...DEFAULT_LOOK, fontFamily: "JetBrains Mono" }} />;
}
```

- The pane goes inside a `<Void>` of a native window or a canvas and fills the space its parent gives it.
  The embedder's `build.ms` needs `globalImports: ["../neon/src/converters"]` and, in `deps`,
  `neon: "file:../neon"` (or `pulse`, which Neon imports). The parser's C comes with the import.
- `watchText` calls once per transaction, undo or redo, after the edit, with the cursors and
  `isDirty()` in place. Edit through the `Editor` (`replaceSelections`, or `begin`, `change`, `end`),
  never `doc.splice`, which neither undoes nor is heard.
- For several panes on one file, keep the editor `editorFor` gives for as long as the file is open,
  mounted or not, and give each pane one of its own that closes with it:

  ```ms
  function pane(file: Editor, path: string, clip: Clip, syntax: Syntax | null): NeonNode {
  	const editor = editorBeside(file);
  	onCleanup((): void => { editor.close(); });
  	return <EmbeddedPane editor={editor} path={path} clip={clip} syntax={syntax} />;
  }
  ```

  They share the text, the undo steps and the saved state, and each has its own cursors, scroll and
  folds. Undo in any pane, or on `file`, takes back the file's newest edit, also one of a pane closed
  since, and the text and its history outlast the last pane. Hear, save and reload the file through
  `file` alone. Panes close in any order; an edit through a closed editor throws, and so does one while
  another editor's transaction is open.
- The panes of a file share one `syntax`, closed with the file, because each parser parses every
  keystroke again: with two panes on 490 KB of source it took 119 ms shared and 240 ms with one each
  (`syntax.ms` alone, release, a loaded Mac, 2026-12-24).
- When the file changes on disk, `onDisk(stampWas, stampNow, editor.isDirty())` says whether to reload, and
  `reloaded(editor, fileText)`, told to one editor of the file, once, puts the new text in as one undo
  step that keeps every editor's cursors and leaves the file clean. `watchText` hears that edit before
  the file is clean again, so a dirty mark reads `isDirty()` from `watch`, which hears saves too.
- The pane stops the keys it takes; any other goes on to the nodes above it. Without `workspace` those
  include the keys of tabs and pickers, without `save` the save key: the embedder then stores
  `textToSave(editor)`, which first trims and ends the text as the pane's own save does, and calls
  `markSaved()` once it is stored.
- A Mac and an iPad, in a browser there too, have the keymap of `src/input/appleKeys.ms`: command in
  place of control, and other keys where that chord is not free. A test names the platform it presses
  the keys of through `KeysContext`, because its default is the machine the test runs on.
- A `Look` is read once, at mount. Its font must be monospaced: name a family the app has registered,
  because the default takes the window's font. `App` draws in `DEFAULT_LOOK`; what the pane draws
  reads `useLook()`, never the theme's constants.

## Build and run

Run from the repository root: fonts are loaded by relative path.

- Desktop (Ion window, Windows and macOS): `msc build src/app/medic.ms --output=out/medic.exe`, then
  `out/medic.exe <file or folder>`. A folder is the project and opens with no tab; a file's project
  is the nearest folder above it holding `.git`, else its own folder. ctrl+p lists the project's
  files: git's tracked and untracked ones, else a walk. Add `--release` to open large files: building the document of a 100 MB
  file took 0.25 s in release against 2.6 s in debug (2026-10-20).
- Open cost: `msc run --release scripts/openBench.ms -- <megabytes>` times the document build, a
  scroll frame, a keystroke, a find over the whole file and a save's file text on generated text,
  and exits 1 when one of the first three passes its `*_BUDGET_*` constant. At 100 MB on
  2026-10-20: document 281 ms, scroll frame 110 us, keystroke 10 us, file text 490 ms; the frame
  took 135 us on 2026-10-21 once it also looked for the brackets around its caret. Find of
  1.28 M matches on 2026-10-21: 113 ms exact, 269 ms ignoring case and taking whole words; the find
  bar counts every match on each keystroke, so these are its per-keystroke cost at that size. Ignoring
  case, a query holding a letter outside ASCII took 404 ms where an ASCII one took 170 ms (one host,
  2026-12-24).
- Highlight cost: `msc run --release scripts/syntaxBench.ms -- <file>` times the first parse, a
  keystroke's reparse at three places and the tones of 40 lines.
- Web (`runCanvas`, `--os=emcc`): `sh scripts/buildWeb.sh [gl] [wgpu]` writes `out/web/`; serve
  that directory and open `index.html` (`?gl` / `?wgpu` force a backend).
- Language server in the web build: `node scripts/lspBridge.mjs [port] [--trace] [--root <dir>]
  [-- command]` carries a server's stdio over a WebSocket (default port 8766, `msc lsp`); open
  `index.html?lsp=ws://127.0.0.1:8766`. The page's sample is `file:///medic/sample.ms`, which the
  server sees only through the protocol. With `--root`, the server starts in `<dir>` and
  `index.html?lsp=...&file=<path under dir>` opens and saves that file through the bridge, so the
  server reads it and its imports from disk; without `&file=` the page opens with no tab and ctrl+p
  lists the files under `<dir>`, which ctrl+shift+f searches. The bridge answers pages served from this machine only.
- iPad, iPhone and Android: `project.ms` describes both apps for Ion, which writes the Xcode
  and the Gradle project into one directory: install Ion with
  `msc install -g "@metascript/ion@file:../ion"`, then `ion generate project.ms <out>` (it pins the
  `msc` named by `MSC`, else the one on `PATH`). iOS: `xcodebuild -project <out>/Medic.xcodeproj
  -target Medic -sdk iphoneos -allowProvisioningUpdates build`, then `xcrun devicectl device install
  app --device <id> <app>`; the device needs Developer Mode. Android: `cd <out> && ./gradlew
  assembleDebug`, then `adb install -r app/build/outputs/apk/debug/app-debug.apk`. The iOS project
  is the app's `Documents`, shared with the Files app; the Android project is the app's files
  directory, the working directory Void's driver sets. An APK asset has no path, so the Android
  entry reads its font with `readResource` and hands Neon the bytes; on Android `runCanvas`
  returns while the activity runs, so nothing may exit after it.
- Drive the web build: `node scripts/webDrive.mjs <url> <outDir> <step>...` (steps in its header; `hold:ctrl`
  keeps a modifier down across the steps that follow, as the ctrl+tab switcher needs). It runs in a
  background tab of Aside, the person's own browser, so it needs Aside open, takes no focus and closes its
  tab at the end; a run lasts at most 120 s, and it exits 1 when a step fails or the page throws. The
  person's extensions run in that tab: Vimium has to exclude `http://127.0.0.1*`, else the script refuses
  Escape and any key pressed while no text field has the focus. `compose:` sends the page composition
  events, not the browser's own input method.
- Drive the desktop build: `pwsh scripts/desktopDrive.ps1 out/medic.exe <file> <outDir> <step>...`
  (steps in its header, named as in `webDrive.mjs`). It sends messages to medic's own window, so the
  window needs no focus and the screenshots show only that window; keys reach the editor only after
  a `click:` on it.

## Gate

`sh scripts/gate.sh`: every test under `src/`, built as two programs (one of `src/app`, one of the
headless rest) because a build per file took about an hour on a loaded host, 2026-12-24; the bridge's
`node --test scripts/lspBridgeFiles.test.mjs`; the open bench at 100 MB; then both builds above. Names
of its parts (`tests bridge bench desktop gl wgpu`) run only those, so a land can spread them over hosts.
WebGPU has no adapter in headless Chrome on this machine; in Aside the wgpu build renders, so check it
with `scripts/webDrive.mjs` and `?wgpu`.
