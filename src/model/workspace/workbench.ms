import { Document } from "../core/document";
import { Editor } from "../core/editor";
import { single } from "../core/selection";
import { blockCommentOf, docCommentOf, endsWithNewlineOnSave, lineCommentOf, trimsOnSave } from "../core/language";
import { guessIndent } from "../editing/indent";
import { EditorConfigFile, editorConfigFor, indentFor } from "../editing/editorconfig";
import { OnDisk, onDisk, reloaded } from "../editing/reload";
import { Disk } from "./disk";
import { Tabs } from "./tabs";

export const CLOSED_KEPT: int32 = 20;

export class OpenFile {
	readonly key: string;
	readonly editor: Editor;
	readonly uri: string;
	stamp: string;
	conflict: boolean = false;
	overwriteArmed: int32 = -1;

	constructor(key: string, editor: Editor, uri: string, stamp: string) {
		this.key = key;
		this.editor = editor;
		this.uri = uri;
		this.stamp = stamp;
	}
}

export struct Spot {
	key: string;
	at: int32;
}

export interface BenchEvents {
	opened: (file: OpenFile) => void;
	closed: (file: OpenFile) => void;
	moved: () => void;
	revealed: (file: OpenFile, at: int32) => void;
	told: (message: string) => void;
}

export function editorFor(key: string, text: string, configs: EditorConfigFile[]): Editor {
	const editor = new Editor(new Document(text));
	editor.lineComment = lineCommentOf(key);
	editor.blockComment = blockCommentOf(key);
	editor.docComment = docCommentOf(key);
	const settings = editorConfigFor(configs, key);
	editor.indent = indentFor(settings, guessIndent(editor.doc));
	editor.trimOnSave = settings.trimTrailingWhitespace ?? trimsOnSave(key);
	editor.finalNewlineOnSave = settings.insertFinalNewline ?? endsWithNewlineOnSave(key);
	return editor;
}

// The open files and their tabs: loading, saving against what changed on disk, closing, the
// places visited, and the files closed last. `events` hears what the app shows of it.
export class Workbench {
	private disk: Disk;
	private events: BenchEvents;
	private tabs: Tabs = new Tabs();
	private files: Map<string, OpenFile> = new Map<string, OpenFile>();
	private closedSpots: Spot[] = [];
	private backSpots: Spot[] = [];
	private forwardSpots: Spot[] = [];
	private closeArmed: string | null = null;
	private closeArmedVersion: int32 = -1;

	constructor(disk: Disk, events: BenchEvents) {
		this.disk = disk;
		this.events = events;
	}

	keys(): string[] { return this.tabs.keys(); }

	recent(): string[] { return this.tabs.recent(); }

	activeIndex(): int32 { return this.tabs.activeIndex(); }

	file(key: string): OpenFile | null {
		const found = this.files.get(key);
		return found === undefined ? null : found as OpenFile;
	}

	active(): OpenFile | null {
		const key = this.tabs.active();
		return key === null ? null : this.file(key as string);
	}

	open(key: string): string | null {
		const failed = this.load(key, true);
		if (failed === null) { this.events.moved(); }
		return failed;
	}

	goTo(key: string): string | null {
		const from = this.here();
		const failed = this.open(key);
		if (failed !== null) { return failed; }
		if (from !== null && (from as Spot).key != key) {
			this.backSpots.push(from as Spot);
			this.forwardSpots.length = 0;
		}
		return null;
	}

	goToAt(key: string, at: (doc: Document) => int32): string | null {
		const failed = this.goTo(key);
		if (failed !== null) { return failed; }
		this.jumpTo(key, at((this.file(key) as OpenFile).editor.doc));
		return null;
	}

	openBehind(uris: string[]): Result<Editor[], string> {
		const editors: Editor[] = [];
		let failed: string | null = null;
		for (const uri of uris) {
			const key = this.disk.keyOfUri(uri);
			failed = key === null ? `cannot open ${uri}` : this.load(key as string, false);
			if (failed !== null) { break; }
			editors.push((this.file(key as string) as OpenFile).editor);
		}
		if (editors.length > 0) { this.events.moved(); }
		return failed === null ? Result.ok(editors) : Result.err(failed as string);
	}

	save(key: string, text: string): string | null {
		const file = this.file(key) as OpenFile;
		const version = file.editor.doc.version();
		if (file.conflict && file.overwriteArmed != version) {
			file.overwriteArmed = version;
			return `${this.disk.shown(key)} changed on disk since it was read: save again to overwrite it`;
		}
		const failed = this.disk.store(key, text);
		if (failed !== null) { return failed; }
		this.settled(file, this.disk.stamps([key])[0]);
		return null;
	}

	reloadActive(): void {
		const file = this.active();
		if (file !== null) { this.reload(file as OpenFile); }
	}

	checkDisk(): void {
		const keys = this.tabs.keys();
		if (keys.length == 0) { return; }
		const now = this.disk.stamps(keys);
		for (let i = 0; i < (keys.length as int32); i++) {
			const file = this.files.get(keys[i]) as OpenFile;
			const shown = this.disk.shown(file.key);
			match (onDisk(file.stamp, now[i], file.editor.isDirty())) {
				OnDisk.Same => {}
				OnDisk.Reload => { this.reload(file); }
				OnDisk.Conflict => {
					file.stamp = now[i];
					file.conflict = true;
					this.events.told(`${shown} changed on disk while it has unsaved edits`);
				}
				OnDisk.Deleted => {
					file.stamp = "";
					file.editor.markUnsaved();
					this.events.told(`${shown} was deleted on disk`);
				}
			}
		}
	}

	close(key: string): void {
		const file = this.file(key);
		if (file === null) { return; }
		const f = file as OpenFile;
		const version = f.editor.doc.version();
		if (f.editor.isDirty() && !(this.closeArmed == key && this.closeArmedVersion == version)) {
			this.closeArmed = key;
			this.closeArmedVersion = version;
			this.events.told(`${this.disk.shown(key)} has unsaved changes: ctrl+s saves them, closing again drops them`);
			return;
		}
		this.closeArmed = null;
		this.files.delete(key);
		this.closedSpots.push({ key, at: f.editor.selections.primaryRange().head });
		if (this.closedSpots.length > CLOSED_KEPT) { this.closedSpots.shift(); }
		this.tabs.close(key);
		this.events.closed(f);
		this.events.moved();
	}

	closeActive(): void {
		const file = this.active();
		if (file !== null) { this.close((file as OpenFile).key); }
	}

	closeAt(index: int32): void {
		const keys = this.tabs.keys();
		if (index >= 0 && index < keys.length) { this.close(keys[index]); }
	}

	navigate(back: boolean): void {
		const from = back ? this.backSpots : this.forwardSpots;
		const to = back ? this.forwardSpots : this.backSpots;
		while (from.length > 0) {
			const spot = from.pop() as Spot;
			const now = this.here();
			if (this.open(spot.key) !== null) { continue; }
			if (now !== null) { to.push(now as Spot); }
			this.jumpTo(spot.key, spot.at);
			return;
		}
	}

	reopenClosed(): void {
		while (this.closedSpots.length > 0) {
			const spot = this.closedSpots.pop() as Spot;
			if (this.open(spot.key) === null) {
				this.jumpTo(spot.key, spot.at);
				return;
			}
		}
	}

	activateTab(index: int32): void {
		const count = this.tabs.keys().length as int32;
		if (count == 0) { return; }
		this.tabs.activate(index < 0 || index >= count ? count - 1 : index);
		this.events.moved();
	}

	stepTab(forward: boolean): void {
		if (forward) { this.tabs.next(); } else { this.tabs.previous(); }
		this.events.moved();
	}

	private here(): Spot | null {
		const file = this.active();
		if (file === null) { return null; }
		return { key: (file as OpenFile).key, at: (file as OpenFile).editor.selections.primaryRange().head };
	}

	private jumpTo(key: string, at: int32): void {
		const file = this.file(key);
		if (file === null) { return; }
		const f = file as OpenFile;
		const inside = Math.max(0, Math.min(at, f.editor.doc.length()));
		f.editor.select(single(inside));
		this.events.revealed(f, inside);
	}

	private load(key: string, activate: boolean): string | null {
		if (this.files.has(key)) {
			if (activate) { const _added = this.tabs.open(key); }
			return null;
		}
		const stamp = this.disk.stamps([key])[0];
		const read = this.disk.read(key);
		if (read.error !== null) { return read.error as string; }
		const file = new OpenFile(key, editorFor(key, read.text, this.disk.editorConfigs(key)), read.uri, stamp);
		this.files.set(key, file);
		if (activate) { const _opened = this.tabs.open(key); } else { const _added = this.tabs.add(key); }
		this.events.opened(file);
		return null;
	}

	private reload(file: OpenFile): void {
		const stamp = this.disk.stamps([file.key])[0];
		const read = this.disk.read(file.key);
		if (read.error !== null) {
			this.events.told(read.error as string);
			return;
		}
		reloaded(file.editor, read.text);
		this.settled(file, stamp);
	}

	private settled(file: OpenFile, stamp: string): void {
		file.stamp = stamp;
		file.conflict = false;
		file.overwriteArmed = -1;
	}
}

when (testBuild) {
	import { FileText } from "./disk";
	import { Query } from "../navigation/find";
	import { ProjectResults } from "./projectSearch";

	class FakeDisk {
		texts: Map<string, string> = new Map<string, string>();
		stampOf: Map<string, string> = new Map<string, string>();
		configs: EditorConfigFile[] = [];
		refusesStore: string | null = null;
		stored: string[] = [];

		put(key: string, text: string, stamp: string): void {
			this.texts.set(key, text);
			this.stampOf.set(key, stamp);
		}

		drop(key: string): void {
			this.texts.delete(key);
			this.stampOf.delete(key);
		}

		disk(): Disk {
			return {
				read: (key: string): FileText => {
					const text = this.texts.get(key);
					return text === undefined ? { text: "", uri: "", error: `cannot read ${key}` }
						: { text: text as string, uri: `file:///p/${key}`, error: null };
				},
				store: (key: string, text: string): string | null => {
					if (this.refusesStore !== null) { return this.refusesStore; }
					this.stored.push(`${key}=${text}`);
					this.texts.set(key, text);
					this.stampOf.set(key, `${this.stampOf.get(key) ?? ""}+`);
					return null;
				},
				stamps: (keys: string[]): string[] => keys.map((k: string): string => this.stampOf.get(k) ?? ""),
				files: (): string[] => [],
				search: (q: Query, openDoc: (key: string) => Document | null): ProjectResults => ({ files: [], matches: 0, limitReached: false }),
				editorConfigs: (key: string): EditorConfigFile[] => this.configs,
				keyOf: (shown: string): string => shown,
				keyOfUri: (uri: string): string | null => uri.startsWith("file:///p/") ? uri.byteSlice(10, uri.byteLength) : null,
				shown: (key: string): string => key,
				inProject: (uri: string): boolean => uri.startsWith("file:///p/"),
			};
		}
	}

	class Heard {
		told: string[] = [];
		opened: string[] = [];
		closed: string[] = [];
		revealed: string[] = [];
		moves: int32 = 0;

		events(): BenchEvents {
			return {
				opened: (file: OpenFile): void => { this.opened.push(file.key); },
				closed: (file: OpenFile): void => { this.closed.push(file.key); },
				moved: (): void => { this.moves += 1; },
				revealed: (file: OpenFile, at: int32): void => { this.revealed.push(`${file.key}@${at}`); },
				told: (message: string): void => { this.told.push(message); },
			};
		}
	}

	function bench(): [Workbench, FakeDisk, Heard] {
		const fake = new FakeDisk();
		fake.put("a.ms", "alpha\nbeta\n", "1");
		fake.put("b.ms", "bravo\n", "1");
		fake.put("c.ms", "charlie\n", "1");
		const heard = new Heard();
		return [new Workbench(fake.disk(), heard.events()), fake, heard];
	}

	function typed(file: OpenFile | null, text: string): void {
		const e = (file as OpenFile).editor;
		e.select(single(0));
		e.replaceEach([text]);
	}

	test "opening a file reads it once, activates it, and a file that cannot be read opens nothing" {
		const [w, _fake, heard] = bench();
		assert w.open("a.ms") === null && w.open("b.ms") === null && w.open("a.ms") === null;
		assert w.keys().join(",") == "a.ms,b.ms" && (w.active() as OpenFile).key == "a.ms";
		assert heard.opened.join(",") == "a.ms,b.ms" && heard.moves == 3;
		assert w.open("nope.ms") == "cannot read nope.ms" && w.keys().length == 2 && heard.moves == 3;
		assert (w.file("a.ms") as OpenFile).uri == "file:///p/a.ms" && (w.file("a.ms") as OpenFile).editor.doc.text() == "alpha\nbeta\n";
	}

	test "a new file's editor takes its indent and save rules from the editorconfig, else from its text" {
		const fake = new FakeDisk();
		fake.put("x.ms", "a\n\tb\n", "1");
		fake.configs = [{ dir: "", text: "[*]\nindent_style = space\nindent_size = 2\ninsert_final_newline = false\n" }];
		const w = new Workbench(fake.disk(), new Heard().events());
		const _o = w.open("x.ms");
		const e = (w.active() as OpenFile).editor;
		assert e.indent == "  " && !e.finalNewlineOnSave && e.lineComment == "// ";
		assert editorFor("y.ms", "a\n\tb\n", []).indent == "\t";
	}

	test "a save writes the file and takes its new stamp" {
		const [w, fake, _heard] = bench();
		const _o = w.open("a.ms");
		assert w.save("a.ms", "new") === null && fake.stored.join(",") == "a.ms=new";
		assert (w.file("a.ms") as OpenFile).stamp == "1+";
		fake.refusesStore = "disk full";
		assert w.save("a.ms", "again") == "disk full" && (w.file("a.ms") as OpenFile).stamp == "1+";
	}

	test "a file changed on disk under unsaved edits saves only when asked twice at the same version" {
		const [w, fake, heard] = bench();
		const _o = w.open("a.ms");
		typed(w.active(), "x");
		fake.put("a.ms", "theirs\n", "2");
		w.checkDisk();
		assert heard.told.join("|") == "a.ms changed on disk while it has unsaved edits";
		w.checkDisk();
		assert heard.told.length == 1;
		assert w.save("a.ms", "mine") == "a.ms changed on disk since it was read: save again to overwrite it";
		typed(w.active(), "y");
		assert w.save("a.ms", "mine") !== null && fake.stored.length == 0;
		assert w.save("a.ms", "mine") === null && fake.stored.join(",") == "a.ms=mine";
		assert !(w.file("a.ms") as OpenFile).conflict;
		typed(w.active(), "z");
		assert w.save("a.ms", "free") === null;
	}

	test "a clean file changed on disk reloads, and one deleted on disk turns unsaved" {
		const [w, fake, heard] = bench();
		const _a = w.open("a.ms");
		const _b = w.open("b.ms");
		fake.put("a.ms", "fresh\n", "2");
		fake.drop("b.ms");
		w.checkDisk();
		const a = w.file("a.ms") as OpenFile;
		assert a.editor.doc.text() == "fresh\n" && !a.editor.isDirty() && a.stamp == "2";
		assert (w.file("b.ms") as OpenFile).editor.isDirty() && heard.told.join("|") == "b.ms was deleted on disk";
		w.checkDisk();
		assert heard.told.length == 1;
	}

	test "a reload that cannot read the file tells why and keeps the text" {
		const [w, fake, heard] = bench();
		const _a = w.open("a.ms");
		fake.texts.delete("a.ms");
		fake.stampOf.set("a.ms", "3");
		w.checkDisk();
		assert heard.told.join("|") == "cannot read a.ms" && (w.active() as OpenFile).editor.doc.text() == "alpha\nbeta\n";
		w.reloadActive();
		assert heard.told.length == 2;
	}

	test "closing a dirty tab asks first, closes on the second try, and asks again after another edit" {
		const [w, _fake, heard] = bench();
		const _a = w.open("a.ms");
		typed(w.active(), "x");
		w.closeActive();
		assert w.keys().length == 1 && heard.told[0] == "a.ms has unsaved changes: ctrl+s saves them, closing again drops them";
		typed(w.active(), "y");
		w.closeActive();
		assert w.keys().length == 1 && heard.told.length == 2;
		w.closeActive();
		assert w.keys().length == 0 && heard.closed.join(",") == "a.ms" && w.active() === null;
	}

	test "a closed tab reopens with its caret, the last closed first, skipping files that are gone" {
		const [w, fake, heard] = bench();
		const _a = w.open("a.ms");
		(w.active() as OpenFile).editor.select(single(7));
		const _b = w.open("b.ms");
		w.close("a.ms");
		w.close("b.ms");
		fake.drop("b.ms");
		w.reopenClosed();
		assert w.keys().join(",") == "a.ms" && heard.revealed.join(",") == "a.ms@7";
		w.reopenClosed();
		assert w.keys().join(",") == "a.ms";
	}

	test "only the last twenty closed tabs are kept" {
		const fake = new FakeDisk();
		const w = new Workbench(fake.disk(), new Heard().events());
		for (let i = 0; i < 25; i++) {
			fake.put(`f${i}`, "", "1");
			const _o = w.open(`f${i}`);
			w.close(`f${i}`);
		}
		let reopened = 0;
		for (let i = 0; i < 25; i++) {
			const before = w.keys().length;
			w.reopenClosed();
			if (w.keys().length > before) { reopened += 1; }
		}
		assert reopened == CLOSED_KEPT;
	}

	test "going to another file remembers where the caret was, and back and forward return there" {
		const [w, _fake, heard] = bench();
		const _a = w.open("a.ms");
		(w.active() as OpenFile).editor.select(single(3));
		assert w.goToAt("b.ms", (doc: Document): int32 => 2) === null;
		assert heard.revealed.join(",") == "b.ms@2";
		w.navigate(true);
		assert (w.active() as OpenFile).key == "a.ms" && heard.revealed.join(",") == "b.ms@2,a.ms@3";
		w.navigate(false);
		assert (w.active() as OpenFile).key == "b.ms" && heard.revealed.join(",") == "b.ms@2,a.ms@3,b.ms@2";
		w.navigate(false);
		assert heard.revealed.length == 3;
	}

	test "going back skips a place whose file cannot be opened any more" {
		const [w, fake, heard] = bench();
		const _a = w.open("a.ms");
		const _b = w.goTo("b.ms");
		const _c = w.goTo("c.ms");
		w.close("a.ms");
		fake.drop("a.ms");
		w.close("b.ms");
		fake.drop("b.ms");
		fake.put("d.ms", "delta
", "1");
		const _d = w.goTo("d.ms");
		w.navigate(true);
		assert (w.active() as OpenFile).key == "c.ms" && heard.revealed.join(",") == "c.ms@0";
		w.navigate(true);
		assert (w.active() as OpenFile).key == "c.ms" && heard.revealed.length == 1;
	}

	test "a jump past the end of the file lands on its end, and going to a file that fails keeps history" {
		const [w, _fake, heard] = bench();
		const _a = w.open("a.ms");
		assert w.goToAt("b.ms", (doc: Document): int32 => 999) === null && heard.revealed.join(",") == "b.ms@6";
		assert w.goTo("gone.ms") == "cannot read gone.ms";
		w.navigate(true);
		assert (w.active() as OpenFile).key == "a.ms";
	}

	test "files a workspace edit reaches open behind the active tab without taking it" {
		const [w, _fake, heard] = bench();
		const _a = w.open("a.ms");
		const r = w.openBehind(["file:///p/b.ms", "file:///p/c.ms"]);
		assert r.ok;
		if (r.ok) { assert r.value.length == 2 && r.value[0].doc.text() == "bravo\n"; }
		assert w.keys().join(",") == "a.ms,c.ms,b.ms" && (w.active() as OpenFile).key == "a.ms";
		const bad = w.openBehind(["file:///elsewhere/x.ms"]);
		assert !bad.ok;
		if (!bad.ok) { assert bad.error == "cannot open file:///elsewhere/x.ms"; }
		assert heard.moves == 2;
	}

	test "a tab number past the last tab picks the last one, and stepping wraps around" {
		const [w, _fake, _heard] = bench();
		w.activateTab(0);
		const _a = w.open("a.ms");
		const _b = w.open("b.ms");
		const _c = w.open("c.ms");
		w.activateTab(0);
		assert (w.active() as OpenFile).key == "a.ms";
		w.activateTab(-1);
		assert (w.active() as OpenFile).key == "c.ms";
		w.activateTab(8);
		assert (w.active() as OpenFile).key == "c.ms";
		w.stepTab(true);
		assert (w.active() as OpenFile).key == "a.ms";
		w.closeAt(0);
		w.closeAt(5);
		assert w.keys().join(",") == "b.ms,c.ms";
	}
}
