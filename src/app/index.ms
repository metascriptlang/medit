export { EmbeddedPane, EmbeddedPaneProps } from "./components/features/editor/embeddedPane";
export { DEFAULT_LOOK, Look } from "./theme";
export { Clip } from "../commands/index";
export { Document } from "../model/core/document";
export { Editor } from "../model/core/editor";
export { editorBeside, editorFor } from "../model/editing/fileEditor";
export { OnDisk, onDisk, reloaded } from "../model/editing/reload";
export { textToSave } from "../model/editing/saveEdits";
export { Severity } from "../model/assist/diagnostics";
export { Workspace } from "../model/workspace/workspace";
export { Syntax, syntaxFor } from "../syntax/syntax";
export { Tone } from "../view/tone";

when (testBuild) {
	import { readFile } from "std/fs";
	import { dirname, join, normalize } from "std/fs/path";
	import { Host, HostNode, MockNode, NeonNode, fireEvent, fireEventWith, mockHost, mockNode, render } from "../../../neon/src/render/host";
	import { flush } from "../../../neon/src/core/runtime";
	import { createSignal } from "../../../neon/src/core/signal";
	import { onCleanup } from "../../../neon/src/core/cleanup";
	import { Show } from "../../../neon/src/macros/ui/flow";
	import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
	import { Style } from "../../../neon/src/render/style";
	import { View } from "../../../neon/src/components/primitives";
	import { KeyPlatform } from "../input/keymap";
	import { textsIn } from "./components/ui/testing";
	import { KeysContext } from "./keys";
	import { start } from "../model/core/selection";
	import { Session } from "../lsp/session";
	import { framed } from "../lsp/protocol/rpc";
	import { initialized } from "../lsp/testing";
	import { placesHeld } from "../model/testing";
	import { Clip, DEFAULT_LOOK, Document, Editor, EmbeddedPane, Look, Severity, Syntax, Tone, OnDisk, editorBeside, editorFor, onDisk, reloaded, syntaxFor, textToSave } from "./index";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	// A window whose one focused node hears each key first, then the nodes above it until one stops
	// it, as Neon's Void host sends them; what reaches the embedder's own view is in `heard`.
	class EmbedderWindow {
		readonly root: MockNode = mockNode("root");
		readonly heard: string[] = [];
		focused: MockNode | null = null;

		constructor(panes: NeonNode, private width: float64 = 700, keys: KeyPlatform = KeyPlatform.Other) {
			const host: Host = {
				...mockHost(),
				focus: (node: HostNode, on: boolean): void => { this.focus(node as unknown as MockNode); },
			};
			render(<KeysContext value={keys}>
				<View onKeyDown={(e: NeonEvent): void => { this.heard.push(chordOf(e)); }}>{panes}</View>
			</KeysContext>, host, this.root as unknown as HostNode);
			flush();
			this.layOutAll();
		}

		layOutAll(): void {
			for (let i = 0; i < 2; i++) {
				this.layOut(this.root);
				flush();
			}
		}

		private layOut(n: MockNode): void {
			const size: NeonEvent = { ...neonEvent("layout"), width: this.width, height: 350 };
			fireEventWith(n, "onLayout", size);
			for (const c of n.children) { this.layOut(c); }
		}

		focus(next: MockNode): void {
			if (next === this.focused) { return; }
			if (this.focused !== null) { fireEvent(this.focused as MockNode, "onBlur"); }
			this.focused = next;
			fireEvent(next, "onFocus");
			flush();
		}

		press(chord: string, text: string = ""): void {
			const parts = chord.split("+");
			const e: NeonEvent = {
				...neonEvent("keydown"), key: parts[parts.length - 1], text,
				ctrlKey: parts.includes("ctrl"), altKey: parts.includes("alt"), shiftKey: parts.includes("shift"), metaKey: parts.includes("meta"),
			};
			let at = this.focused;
			while (at !== null && !e.propagationStopped) {
				fireEventWith(at as MockNode, "onKeyDown", e);
				at = (at as MockNode).parent;
			}
			flush();
		}

		type(text: string): void {
			for (const c of text) { this.press(c, c); }
		}

		search(text: string): void {
			fireEventWith(this.focused as MockNode, "onChangeText", { ...neonEvent("change"), value: text });
			flush();
		}

		texts(pane: int32): string[] { return textsIn(this.pane(pane)); }

		pane(index: int32): MockNode { return this.root.children[0].children[index]; }

		area(pane: int32): MockNode { return nodesIn(this.pane(pane), (n: MockNode): boolean => hears(n, "onPreedit"))[0]; }
	}

	function chordOf(e: NeonEvent): string {
		return (e.ctrlKey ? "ctrl+" : "") + (e.altKey ? "alt+" : "") + (e.shiftKey ? "shift+" : "") + (e.metaKey ? "meta+" : "") + e.key;
	}

	function hears(n: MockNode, name: string): boolean {
		for (const h of n.events) {
			if (h.name == name) { return true; }
		}
		return false;
	}

	function nodesIn(n: MockNode, wanted: (n: MockNode) => boolean): MockNode[] {
		const out: MockNode[] = wanted(n) ? [n] : [];
		for (const c of n.children) {
			for (const found of nodesIn(c, wanted)) { out.push(found); }
		}
		return out;
	}

	function styleOf(n: MockNode): Style { return n.style === null ? {} : n.style as Style; }

	function inColour(n: MockNode, colour: string): MockNode[] {
		return nodesIn(n, (c: MockNode): boolean => styleOf(c).color == colour || styleOf(c).backgroundColor == colour);
	}

	test "an embedder opens a text, types in it, hears each edit with its text and version, undoes it and has the text back" {
		const editor = editorFor("a.ms", "ab\ncd\n");
		const heard: string[] = [];
		const stop = editor.watchText((): void => { heard.push(`${editor.doc.version()}:${editor.doc.slice(0, editor.doc.lineEnd(0))}`); });
		const w = new EmbedderWindow(<EmbeddedPane editor={editor} path="a.ms" clip={NO_CLIP} />);
		assert w.texts(0).includes("ab") && w.texts(0).includes("cd");
		w.press("ArrowRight");
		w.type("xy");
		assert w.texts(0).includes("axyb") && heard.join(",") == "1:axb,2:axyb";
		w.press("ctrl+z");
		assert editor.doc.text() == "ab\ncd\n" && w.texts(0).includes("ab") && heard.length == 3;
		editor.replaceSelections("!");
		flush();
		assert w.texts(0).includes("a!b") && heard.length == 4;
		stop();
		w.type("z");
		assert editor.doc.text() == "a!zb\ncd\n" && heard.length == 4;
	}

	test "a pane with no workspace, server or save shows none of them and leaves their keys to the window" {
		const editor = editorFor("a.txt", "ab\n");
		const w = new EmbedderWindow(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} />);
		const status = (): string => { const all = w.texts(0); return all[all.length - 1]; };
		assert status().trim().startsWith("a.txt ") && !status().includes("·");
		const theirs = ["meta+p", "meta+t", "meta+w", "alt+meta+w", "meta+s", "ctrl+p", "ctrl+t", "ctrl+w", "ctrl+Tab", "alt+1", "ctrl+shift+F", "ctrl+s"];
		for (const chord of theirs) { w.press(chord); }
		assert w.heard.join(",") == theirs.join(",");
		assert editor.doc.version() == 0;
		w.type("x");
		for (const chord of ["ctrl+k", "ctrl+c", "ctrl+z", "ctrl+f"]) { w.press(chord); }
		w.type("q");
		w.press("Backspace");
		w.press("Escape");
		assert w.heard.length == theirs.length;
		w.press("F1");
		w.search("tab");
		const listed = w.texts(0).filter((t: string): boolean => t.includes("tab"));
		assert listed.length == 1 && listed[0].startsWith("tab ");
		w.search("save");
		assert !w.texts(0).some((t: string): boolean => t.startsWith("save "));
	}

	test "a save given to the pane takes the save key and gets the file's text" {
		const editor = editorFor("a.txt", "ab  \r\n");
		const saved: string[] = [];
		const w = new EmbedderWindow(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} save={(text: string): string | null => {
			saved.push(text);
			return null;
		}} />);
		w.press("ctrl+s");
		assert saved.join("|") == "ab\r\n" && w.heard.length == 0 && !editor.isDirty();
	}

	test "an embedder that takes the save key itself stores the text the pane would, and undoes its clean-up in one step" {
		const editor = editorFor("a.txt", "ab  \r\ncd");
		const w = new EmbedderWindow(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} />);
		w.type("x");
		w.press("ctrl+s");
		assert w.heard.join(",") == "ctrl+s" && textToSave(editor) == "xab\r\ncd\r\n";
		editor.markSaved();
		flush();
		assert !editor.isDirty() && w.texts(0).includes("xab");
		w.press("ctrl+z");
		assert editor.doc.text() == "xab  \ncd";
	}

	function onMac(pane: NeonNode): EmbedderWindow { return new EmbedderWindow(pane, 700, KeyPlatform.Apple); }

	test "on a Mac the pane edits with command, option and the text system's control chords, at every cursor" {
		const editor = editorFor("a.txt", "one two\nsix ten\n");
		let clip = "";
		const w = onMac(<EmbeddedPane editor={editor} path="a.txt" clip={{
			write: (text: string): void => { clip = text; },
			read: (done: (text: string) => void): void => { done(clip); },
		}} />);
		const first = (chords: string[]): string => {
			for (const chord of chords) { w.press(chord); }
			return editor.doc.text();
		};
		assert first(["alt+meta+ArrowDown", "meta+ArrowRight", "alt+Backspace"]) == "one \nsix \n";
		assert first(["meta+z"]) == "one two\nsix ten\n" && first(["shift+meta+z"]) == "one \nsix \n";
		assert first(["ctrl+a", "ctrl+d", "ctrl+e", "ctrl+h"]) == "ne\nix\n";
		assert first(["meta+Backspace"]) == "\n\n" && first(["meta+z", "Escape", "meta+ArrowUp", "shift+alt+ArrowRight"]) == "ne\nix\n";
		assert first(["meta+c", "meta+ArrowDown", "meta+v"]) == "ne\nix\nne" && first(["meta+a", "meta+x"]) == "" && clip == "ne\nix\nne";
		assert w.heard.length == 0;
	}

	test "on a Mac a pane with no workspace or save leaves their command chords to the window, and typed option characters are text" {
		const editor = editorFor("a.txt", "ab\n");
		const w = onMac(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} />);
		const theirs = ["meta+p", "meta+t", "meta+w", "alt+meta+w", "meta+s", "ctrl+Tab", "ctrl+1", "shift+meta+]", "shift+meta+f", "meta+j", "ctrl+c"];
		for (const chord of theirs) { w.press(chord); }
		assert w.heard.join(",") == theirs.join(",") && editor.doc.version() == 0;
		w.press("alt+Ω", "Ω");
		assert editor.doc.text() == "Ωab\n" && w.heard.length == theirs.length;
	}

	test "on a Mac command+s saves, command+g steps through the matches and option+command+return replaces them all" {
		const editor = editorFor("a.txt", "a A a\n");
		const saved: string[] = [];
		const w = onMac(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} save={(text: string): string | null => {
			saved.push(text);
			return null;
		}} />);
		w.press("meta+s");
		assert saved.join("|") == "a A a\n";
		w.press("alt+meta+f");
		w.search("a");
		const at = (): int32 => editor.selections.ranges[0].start();
		w.press("ctrl+alt+c");
		w.press("meta+g");
		assert at() == 4;
		w.press("shift+meta+g");
		assert at() == 0;
		w.focus(nodesIn(w.pane(0), (n: MockNode): boolean => hears(n, "onChangeText"))[1]);
		w.search("b");
		w.press("alt+meta+Enter");
		assert editor.doc.text() == "b A b\n" && w.heard.length == 0;
	}

	test "on a Mac the palette writes a command's key as the menus do" {
		const w = onMac(<EmbeddedPane editor={editorFor("a.txt", "ab\n")} path="a.txt" clip={NO_CLIP} />);
		w.press("shift+meta+p");
		w.search("skip to next");
		assert w.texts(0).some((t: string): boolean => t.startsWith("skip to next occurrence") && t.endsWith("⌘K ⌘D"));
	}

	const LIGHT: Look = {
		background: "#0b0001",
		foreground: "#0b0002",
		muted: "#0b0003",
		selection: "#0b0004",
		match: "#0b0005",
		bracket: "#0b0006",
		readHighlight: "#0b0007",
		writeHighlight: "#0b0008",
		currentLine: "#0b0009",
		currentNumber: "#0b000a",
		caret: "#0b000b",
		panel: "#0b000c",
		field: "#0b000d",
		tone: (tone: Tone): string => tone == Tone.Keyword ? "#0b000e" : "#0b000f",
		severity: (severity: Severity): string => "#0b0010",
		fontFamily: "Mono",
		fontSize: 20,
		lineHeight: 30,
		padding: 2,
	};

	function coloursIn(n: MockNode): string[] {
		const out: string[] = [];
		for (const c of nodesIn(n, (m: MockNode): boolean => m.style !== null)) {
			const style = styleOf(c);
			for (const colour of [style.color, style.backgroundColor, style.borderColor, style.textDecorationColor]) {
				if (colour !== null && !out.includes(colour as string)) { out.push(colour as string); }
			}
		}
		return out;
	}

	function fontsIn(n: MockNode): string {
		const out: string[] = [];
		for (const c of nodesIn(n, (m: MockNode): boolean => styleOf(m).fontSize !== null)) {
			const style = styleOf(c);
			const font = `${style.fontSize} ${style.fontFamily === null ? "window" : style.fontFamily as string}`;
			if (!out.includes(font)) { out.push(font); }
		}
		return out.sort().join(",");
	}

	function caretOf(w: EmbedderWindow, pane: int32, look: Look): Style {
		return styleOf(nodesIn(w.pane(pane), (n: MockNode): boolean => styleOf(n).backgroundColor == look.caret)[0]);
	}

	function twoPanes(first: Editor, second: Editor): EmbedderWindow {
		const syntax = syntaxFor("b.ms", second.doc);
		return new EmbedderWindow(<>
			<EmbeddedPane editor={first} path="a.txt" clip={NO_CLIP} />
			<EmbeddedPane editor={second} path="b.ms" clip={NO_CLIP} syntax={syntax} look={LIGHT} />
		</>);
	}

	test "a file changed on disk reaches the pane in one edit that keeps the caret's character, is clean and undoes at once" {
		const editor = editorFor("a.txt", "one\ntwo\nthree\n");
		const w = new EmbedderWindow(<EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} />);
		for (const chord of ["ArrowDown", "ArrowDown", "ArrowRight", "ArrowRight"]) { w.press(chord); }
		const before = caretOf(w, 0, DEFAULT_LOOK);
		const heard: string[] = [];
		const _stop = editor.watchText((): void => { heard.push(editor.doc.text()); });
		assert onDisk("1", "2", editor.isDirty()) == OnDisk.Reload;
		reloaded(editor, "zero\none\ntwo\nthree\n");
		flush();
		assert w.texts(0).includes("zero") && w.texts(0).includes("three");
		const after = caretOf(w, 0, DEFAULT_LOOK);
		assert after.left == before.left && (after.top as float64) == (before.top as float64) + 18;
		assert heard.join("|") == "zero\none\ntwo\nthree\n" && !editor.isDirty();
		w.press("ctrl+z");
		assert editor.doc.text() == "one\ntwo\nthree\n" && !w.texts(0).includes("zero") && !editor.canUndo();
	}

	test "two panes in one window each draw in their own look, on cells measured in their own font" {
		const w = twoPanes(editorFor("a.txt", "f(a)\n"), editorFor("b.ms", "let b = (1);\n"));
		for (const pane of [0, 1]) {
			w.focus(w.area(pane));
			w.press("ArrowRight");
			w.press("shift+ArrowRight");
			w.press("ctrl+h");
			w.search("(");
			w.focus(w.area(pane));
			w.press("F1");
		}
		const theirs = coloursIn(w.pane(1));
		assert theirs.length >= 10 && theirs.every((c: string): boolean => c.startsWith("#0b"));
		assert coloursIn(w.pane(0)).every((c: string): boolean => !c.startsWith("#0b"));
		assert fontsIn(w.pane(0)) == "12 window,14 window" && fontsIn(w.pane(1)) == "18 Mono,20 Mono";
		const mine = caretOf(w, 0, DEFAULT_LOOK);
		const other = caretOf(w, 1, LIGHT);
		assert mine.left == (6 + 2) * 7 && mine.height == 18;
		assert other.left == (6 + 9) * 10 && other.height == 30;
		assert styleOf(w.pane(0)).padding == DEFAULT_LOOK.padding && styleOf(w.pane(1)).padding == 2;
	}

	test "only the pane that has the focus takes the keys and blinks its caret" {
		const first = editorFor("a.txt", "a\n");
		const second = editorFor("b.ms", "b\n");
		const w = twoPanes(first, second);
		w.type("2");
		w.focus(w.area(0));
		w.type("1");
		w.press("ctrl+f");
		w.press("Escape");
		assert first.doc.text() == "1a\n" && second.doc.text() == "2b\n";
		assert nodesIn(w.pane(1), (n: MockNode): boolean => hears(n, "onChangeText")).length == 0;
		let blinked = false;
		for (let i = 0; i < 100 && !blinked; i++) {
			await new Promise<int32>((done: (n: int32) => void): void => { setTimeout((): void => { done(0); }, 50); });
			flush();
			blinked = caretOf(w, 0, DEFAULT_LOOK).opacity == 0;
			assert caretOf(w, 1, LIGHT).opacity == 1;
		}
		assert blinked;
	}

	interface Reached {
		files: string[];
		fromTheme: string[];
	}

	// The modules of this repository an import of `path` brings in, less what only their tests
	// import, and the names they take from the theme.
	function follow(path: string, into: Reached): void {
		if (into.files.includes(path)) { return; }
		into.files.push(path);
		if (path.startsWith("../")) { return; }
		const read = readFile(`${path}.ms`);
		if (!read.ok) { throw new Error(`cannot read ${path}.ms: the tests run from the repository's root`); }
		const code = read.value.split("when (testBuild)")[0];
		for (const line of code.split("\n")) {
			const parts = line.split(" from \".");
			if (parts.length < 2) { continue; }
			const target = normalize(join(dirname(path), "." + parts[1].split("\"")[0])).replaceAll("\\", "/");
			if (target == "src/app/theme") {
				for (const name of parts[0].split("{")[1].split("}")[0].split(",")) { into.fromTheme.push(name.trim()); }
			}
			follow(target, into);
		}
	}

	test "the find bar and the palette of a narrow pane stay inside it" {
		const w = new EmbedderWindow(<EmbeddedPane editor={editorFor("a.txt", "ab\n")} path="a.txt" clip={NO_CLIP} />, 200);
		const barWidth = (): float64 => styleOf(((w.focused as MockNode).parent as MockNode)).width as float64;
		w.press("ctrl+f");
		assert barWidth() == 200 - DEFAULT_LOOK.padding * 4;
		w.press("Escape");
		w.press("F1");
		assert barWidth() == 200;
	}

	test "a pane that is not active takes no room, and shows its text again with the focus once it is" {
		const [active, setActive] = createSignal<boolean>(false);
		const [asked, ask] = createSignal<int32>(0);
		const w = new EmbedderWindow(<EmbeddedPane editor={editorFor("a.txt", "ab\n")} path="a.txt" clip={NO_CLIP} active={active()} focusAsked={asked()} />);
		assert styleOf(w.pane(0)).display == "none" && w.texts(0).length == 0 && w.focused === null;
		setActive(true);
		flush();
		w.layOutAll();
		assert styleOf(w.pane(0)).display == "flex" && w.texts(0).includes("ab") && w.focused === w.area(0);
		w.focus(w.root);
		ask(1);
		flush();
		assert w.focused === w.area(0);
	}

	test "the index brings in no window, picker, disk or platform, and the pane takes no colour or size around its look" {
		const reached: Reached = { files: [], fromTheme: [] };
		follow("src/app/index", reached);
		assert reached.files.includes("src/app/components/features/editor/textArea") && reached.files.includes("../neon/src/render/node");
		const refused = [
			"src/app/app", "src/app/platform", "src/app/diskHost", "src/app/files/", "src/app/lsp/", "src/app/services/", "src/model/workspace/disk",
			"src/app/components/features/quickOpen/", "src/app/components/features/symbols/", "src/app/components/features/search/",
			"src/app/components/features/tabs/", "../neon/src/platform/", "../ion/",
		];
		const found = reached.files.filter((f: string): boolean => refused.some((r: string): boolean => f.startsWith(r)));
		assert found.join(",") == "";
		const allowed = ["Look", "useLook", "LookContext", "DEFAULT_LOOK", "FADED_ALPHA", "GAP"];
		assert reached.fromTheme.length > 20 && reached.fromTheme.filter((n: string): boolean => !allowed.includes(n)).join(",") == "";
	}

	class FilePanes {
		readonly editors: Map<int32, Editor> = new Map<int32, Editor>();
		readonly window: EmbedderWindow;
		private shows: ((on: boolean) => void)[] = [];

		constructor(file: Editor, open: boolean, session: Session | null = null) {
			const [first, showFirst] = createSignal<boolean>(open);
			const [second, showSecond] = createSignal<boolean>(open);
			this.shows = [(on: boolean): void => { showFirst(on); }, (on: boolean): void => { showSecond(on); }];
			const pane = (index: int32): NeonNode => {
				const editor = editorBeside(file);
				this.editors.set(index, editor);
				onCleanup((): void => { editor.close(); });
				return <EmbeddedPane editor={editor} path="a.txt" clip={NO_CLIP} session={session} />;
			};
			this.window = new EmbedderWindow(<>
				<View><Show when={first()}>{pane(0)}</Show></View>
				<View><Show when={second()}>{pane(1)}</Show></View>
			</>);
		}

		show(index: int32, on: boolean): void {
			this.shows[index](on);
			flush();
			this.window.layOutAll();
		}

		press(index: int32, chord: string): void {
			this.window.focus(this.window.area(index));
			this.window.press(chord);
		}

		type(index: int32, text: string): void {
			this.window.focus(this.window.area(index));
			this.window.type(text);
		}

		caret(index: int32): int32 { return (this.editors.get(index) as Editor).selections.ranges[0].head; }

		lines(index: int32): string {
			return this.window.texts(index).filter((t: string): boolean => t.startsWith("line")).slice(0, 3).join(",");
		}
	}

	function numbered(n: int32): string {
		let text = "";
		for (let i = 1; i <= n; i++) { text += `line ${i}\n`; }
		return text;
	}

	test "two panes on one file each have their own caret and scroll and show each other's edits" {
		const file = editorFor("a.txt", numbered(60));
		const p = new FilePanes(file, true);
		for (const _i of [0, 1]) { p.press(1, "PageDown"); }
		const below = p.lines(1);
		assert p.lines(0) == "line 1,line 2,line 3" && below != p.lines(0);
		p.type(0, "new");
		p.press(0, "Enter");
		p.press(0, "Enter");
		assert file.doc.line(0) == "new" && p.lines(1) == below;
		p.type(1, "x");
		const line = file.doc.lineOf(p.caret(1));
		assert file.doc.line(line).startsWith("x") && file.doc.line(0) == "new" && p.window.texts(1).includes(file.doc.line(line));
		p.press(1, "ctrl+Home");
		assert p.lines(1).startsWith("line 1,") && p.window.texts(1).includes("new") && p.caret(0) == 5;
	}

	test "a line break put in for a space above another pane's caret moves its line number and its place in the status line" {
		const file = editorFor("a.txt", "a b\ncd\n");
		file.replaceSelections("x");
		const p = new FilePanes(file, true);
		p.press(1, "ctrl+Home");
		p.press(1, "ArrowDown");
		for (const chord of ["ctrl+Home", "ArrowRight", "ArrowRight", "shift+ArrowRight", "Enter"]) { p.press(0, chord); }
		assert file.doc.text() == "xa\nb\ncd\n" && p.caret(1) == 5;
		const texts = p.window.texts(1);
		assert texts[texts.length - 1].trim().endsWith("3:1");
		const current = inColour(p.window.pane(1), DEFAULT_LOOK.currentNumber);
		assert current.length == 1 && textsIn(current[0]).join("").trim() == "3";
	}

	test "a file kept with no pane of its own hears every edit, undo, redo and reload of its panes once, and is unsaved or clean right after" {
		const file = editorFor("a.txt", "ab\n");
		const heard: string[] = [];
		const _stop = file.watchText((): void => { heard.push(file.doc.line(0)); });
		const p = new FilePanes(file, true);
		const after = (text: string, unsaved: boolean): boolean => {
			const once = heard.length == 1 && heard[0] == text && file.isDirty() == unsaved;
			heard.length = 0;
			return once && p.window.texts(0).includes(text) && p.window.texts(1).includes(text);
		};
		p.type(0, "x");
		assert after("xab", true);
		p.press(1, "End");
		p.type(1, "y");
		assert after("xaby", true);
		p.press(0, "ctrl+z");
		assert after("xab", true);
		p.press(1, "ctrl+z");
		assert after("ab", false);
		p.press(1, "ctrl+y");
		assert after("xab", true);
		file.markSaved();
		assert heard.length == 0 && !file.isDirty();
		reloaded(file, "xabz\n");
		flush();
		assert after("xabz", false);
		p.press(1, "ctrl+z");
		assert after("xab", true);
		p.press(0, "ctrl+y");
		assert after("xabz", false);
	}

	test "panes of a file close in any order, and what a closed one did is undone and redone from the other and from the file" {
		for (const closed of [0, 1]) {
			const left = 1 - closed;
			const file = editorFor("a.txt", "ab\n");
			const p = new FilePanes(file, true);
			p.type(left, "1");
			p.type(closed, "2");
			const typed = file.doc.line(0);
			p.show(closed, false);
			assert p.window.texts(closed).length == 0 && p.window.texts(left).includes(typed);
			p.press(left, "ctrl+z");
			assert file.doc.line(0) == "1ab" && p.window.texts(left).includes("1ab");
			p.press(left, "ctrl+y");
			assert file.doc.line(0) == typed;
			p.show(left, false);
			assert file.undo() && file.undo() && file.doc.line(0) == "ab" && !file.isDirty();
			assert file.redo() && file.redo() && file.doc.line(0) == typed;
		}
	}

	test "with no pane open the file keeps its unsaved text and history, and a pane opened later undoes a closed one's edit and a reload" {
		const file = editorFor("a.txt", "ab\ncd\n");
		const p = new FilePanes(file, false);
		p.show(0, true);
		p.type(0, "x");
		p.show(0, false);
		assert file.isDirty() && textToSave(file) == "xab\ncd\n";
		file.markSaved();
		reloaded(file, "new\nxab\ncd\n");
		p.show(1, true);
		assert p.window.texts(1).includes("new") && p.window.texts(1).includes("xab");
		p.press(1, "ctrl+End");
		p.press(1, "ctrl+z");
		assert file.doc.text() == "xab\ncd\n" && file.isDirty() && !p.window.texts(1).includes("new");
		assert p.caret(1) == file.doc.length();
		p.press(1, "ctrl+z");
		assert file.doc.text() == "ab\ncd\n" && p.window.texts(1).includes("ab");
	}

	test "an edit the language server asks for reaches the pane that is left, whichever closed" {
		for (const closed of [0, 1]) {
			const file = editorFor("a.txt", "ab\n");
			const [server, wire] = initialized("{\"textDocumentSync\":2}");
			const session = new Session(server, "server", file.doc, "file:///a.txt", "text", (): string => "", (s: Session): void => {});
			const p = new FilePanes(file, true, session);
			p.show(closed, false);
			const edit = `{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"newText":"late"}`;
			server.receive(framed(`{"jsonrpc":"2.0","id":9,"method":"workspace/applyEdit","params":{"edit":{"changes":{"file:///a.txt":[${edit}]}}}}`));
			flush();
			assert wire.sent.some((m: string): boolean => m.includes("\"applied\":true")) && p.window.texts(1 - closed).includes("lateb");
			p.type(1 - closed, "x");
			assert wire.sent.filter((m: string): boolean => m.includes("didChange")).length == 2;
		}
	}

	test "a closed pane leaves none of its places in the text of the file" {
		const file = editorFor("a.txt", "f {\n\tg\n}\n".repeat(20));
		const p = new FilePanes(file, false);
		p.show(0, true);
		for (const chord of ["ctrl+End", "ctrl+Home", "ctrl+k", "ctrl+0"]) { p.press(0, chord); }
		assert placesHeld(file.doc) > 40;
		p.show(0, false);
		assert placesHeld(file.doc) == 0;
	}
}
