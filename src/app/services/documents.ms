import { Accessor, Setter, createSignal } from "../../../../neon/src/core/signal";
import { createMemo } from "../../../../neon/src/core/memo";
import { createRoot } from "../../../../neon/src/core/owner";
import { onCleanup } from "../../../../neon/src/core/cleanup";
import { createEffect } from "../../../../neon/src/core/effect";
import { Cleanup } from "../../../../neon/src/core/types";
import { Editor } from "../../model/core/editor";
import { acceptLater } from "../../model/core/lateEdits";
import { OpenFile, Workbench } from "../../model/workspace/workbench";
import { Syntax, syntaxFor } from "../../syntax/syntax";
import { Session } from "../../lsp/session";
import { Away, editsIn } from "../../lsp/workspaceEdit";
import { defaultKeymap } from "../../input/keymap";
import { createTick } from "../components/ui/tracked";
import { useKeys } from "../keys";
import { Platform } from "../platform";
import { Notices, createNotices } from "./notices";
import { Servers, createServers } from "./servers";

const DISK_POLL_MS: int32 = 1000;

export interface Item {
	file: OpenFile;
	syntax: Syntax | null;
	session: Session | null;
	serverNote: string;
	dirty: Accessor<boolean>;
	reveal: Accessor<int32>;
	revealAt: Setter<int32>;
	told: Accessor<string>;
	tell: Setter<string>;
	run: (command: string) => void;
	dispose: () => void;
}

function itemFor(file: OpenFile, session: Session | null, serverNote: string): Item {
	const syntax = syntaxFor(file.key, file.editor.doc);
	return createRoot<Item>((dispose: () => void): Item => {
		onCleanup((): void => {
			if (syntax !== null) { (syntax as Syntax).close(); }
			file.editor.close();
		});
		const edits = createTick((changed: () => void): () => void => file.editor.watch(changed));
		const dirty = createMemo<boolean>((): boolean => {
			edits();
			return file.editor.isDirty();
		});
		const [reveal, revealAt] = createSignal<int32>(-1, { equals: false });
		const [told, tell] = createSignal<string>("", { equals: false });
		return { file, syntax, session, serverNote, dirty, reveal, revealAt, told, tell, run: (command: string): void => {}, dispose };
	});
}

export function acceptedElsewhere(editors: Editor[], files: Away[]): int32 {
	let skipped = 0;
	for (let i = 0; i < (editors.length as int32); i++) {
		const editor = editors[i];
		skipped += acceptLater(editor, editsIn(editor.doc, files[i]), editor.doc.version(), "");
	}
	return skipped;
}

// The open files as the app shows them: the workbench under signals for the tab keys and the
// active key, an item per file with its server session and its signals, the language servers,
// and the notices. Files are checked against the disk while the owner lives.
export class Documents {
	readonly bench: Workbench;
	readonly servers: Servers;
	readonly notices: Notices;
	readonly keys: Accessor<string[]>;
	readonly active: Accessor<string>;
	private items: Map<string, Item> = new Map<string, Item>();
	private leaving: Item[] = [];
	private listed: () => void = (): void => {};
	private moved: () => void = (): void => {};

	constructor(platform: Platform, first: string | null, onMoved: () => void) {
		this.notices = createNotices((message: string): boolean => this.toPane(message));
		this.servers = createServers(platform, (files: Away[]): string | null => this.elsewhere(files));
		this.bench = new Workbench(platform.disk, {
			opened: (file: OpenFile): void => {
				const opened = this.servers.open(file.key, file.editor.doc, file.uri);
				this.items.set(file.key, itemFor(file, opened.session, opened.note));
			},
			closed: (file: OpenFile): void => {
				const item = this.items.get(file.key) as Item;
				if (item.session !== null) { (item.session as Session).close(); }
				this.leaving.push(item);
				this.items.delete(file.key);
			},
			moved: (): void => { this.moved(); },
			openedBehind: (): void => { this.listed(); },
			revealed: (file: OpenFile, at: int32): void => { (this.items.get(file.key) as Item).revealAt(at); },
			told: (message: string): void => { this.notices.tell(message); },
		}, defaultKeymap([], useKeys()).labels().get("save") as string);
		if (first !== null) {
			const failed = this.bench.open(first as string);
			if (failed !== null) { platform.fail(failed as string); }
		}
		const [keys, setKeys] = createSignal<string[]>(this.bench.keys());
		const [active, setActive] = createSignal<string>(this.activeKey());
		this.keys = keys;
		this.active = active;
		this.listed = (): void => {
			setKeys(this.bench.keys());
			setActive(this.activeKey());
		};
		this.moved = (): void => {
			this.listed();
			onMoved();
		};
		createEffect<string[]>((prev: string[] | null): string[] => keys(), (now: string[], prev: string[] | null): Cleanup | null => {
			for (const item of this.leaving) { item.dispose(); }
			this.leaving = [];
			return null;
		});
		onCleanup((): void => { for (const [_key, item] of this.items) { item.dispose(); } });
		const polling = setInterval((): void => { this.bench.checkDisk(); }, DISK_POLL_MS);
		onCleanup((): void => { clearInterval(polling); });
	}

	item(key: string): Item {
		const found = this.items.get(key);
		if (found === undefined) { throw new Error(`no open file ${key}`); }
		return found as Item;
	}

	private activeKey(): string {
		const file = this.bench.active();
		return file === null ? "" : (file as OpenFile).key;
	}

	activeItem(): Item | null {
		const file = this.bench.active();
		return file === null ? null : this.item((file as OpenFile).key);
	}

	// Saves each unsaved file as its pane does. Whether all are stored; one refused is in front, where
	// its status line says why.
	saveAll(): boolean {
		this.bench.checkDisk();
		for (const file of this.bench.unsaved()) { this.item(file.key).run("save"); }
		const refused = this.bench.unsaved().map((f: OpenFile): string => f.key);
		if (refused.length > 0 && !refused.includes(this.activeKey())) { const _shown = this.bench.open(refused[0]); }
		return refused.length == 0;
	}

	private toPane(message: string): boolean {
		const item = this.activeItem();
		if (item === null) { return false; }
		(item as Item).tell(message);
		return true;
	}

	private elsewhere(files: Away[]): string | null {
		const opened = this.bench.openBehind(files.map((f: Away): string => f.uri));
		if (!opened.ok) { return opened.error; }
		const skipped = acceptedElsewhere(opened.value, files);
		if (skipped > 0) { this.notices.tell(`left out ${skipped} edit${skipped == 1 ? "" : "s"} in other files that overlap another`); }
		return null;
	}
}

when (testBuild) {
	import { flush } from "../../../../neon/src/core/runtime";
	import { Document } from "../../model/core/document";
	import { single } from "../../model/core/selection";
	import { MemoryDisk } from "../../model/workspace/testing";
	import { AwayEdit } from "../../lsp/workspaceEdit";
	import { Clip } from "../../commands/index";
	import { setContext } from "../../../../neon/src/render/context";
	import { KeyPlatform } from "../../input/keymap";
	import { KeysContext } from "../keys";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function documentsOver(fake: MemoryDisk, moves: int32[]): [Documents, () => void] {
		return documentsFrom(fake, null, moves, []);
	}

	function documentsFrom(fake: MemoryDisk, first: string | null, moves: int32[], failed: string[]): [Documents, () => void] {
		const platform: Platform = { disk: fake.disk(), clip: NO_CLIP, fail: (message: string): void => { failed.push(message); }, link: null, rootUri: null, processId: null };
		return createRoot<[Documents, () => void]>((dispose: () => void): [Documents, () => void] =>
			[new Documents(platform, first, (): void => { moves[0] = moves[0] + 1; }), dispose]);
	}

	test "the first file opens with the documents, and one that cannot be read fails the start" {
		const moves: int32[] = [0];
		const [docs, dispose] = documentsFrom(filled(), "b.ms", moves, []);
		assert docs.keys().join(",") == "b.ms" && docs.active() == "b.ms" && moves[0] == 0;
		dispose();
		const failed: string[] = [];
		const [none, disposeNone] = documentsFrom(filled(), "nope.ms", [0], failed);
		assert none.keys().length == 0 && failed.join("|") == "cannot read nope.ms";
		disposeNone();
	}

	function filled(): MemoryDisk {
		const fake = new MemoryDisk();
		fake.put("a.ms", "alpha\n", "1");
		fake.put("b.ms", "bravo\n", "1");
		return fake;
	}

	test "the tab keys and the active key follow the workbench, and each move is heard" {
		const moves: int32[] = [0];
		const [docs, dispose] = documentsOver(filled(), moves);
		assert docs.bench.open("a.ms") === null && docs.bench.open("b.ms") === null;
		flush();
		assert docs.keys().join(",") == "a.ms,b.ms" && docs.active() == "b.ms" && moves[0] == 2;
		docs.bench.close("b.ms");
		flush();
		assert docs.keys().join(",") == "a.ms" && docs.active() == "a.ms";
		dispose();
	}

	test "a message goes to the active tab, and with no tab open it stays as the notice" {
		const [docs, dispose] = documentsOver(filled(), [0]);
		assert docs.bench.open("nope.ms") == "cannot read nope.ms";
		docs.notices.tell("cannot read nope.ms");
		flush();
		assert docs.notices.notice() == "cannot read nope.ms";
		const _a = docs.bench.open("a.ms");
		docs.notices.tell("saved");
		flush();
		assert docs.item("a.ms").told() == "saved" && docs.notices.notice() == "cannot read nope.ms";
		dispose();
	}

	test "an item's dirty mark changes on the first edit and on save, and not on every keystroke" {
		const [docs, dispose] = documentsOver(filled(), [0]);
		const _a = docs.bench.open("a.ms");
		const item = docs.item("a.ms");
		let runs = 0;
		const mark = createRoot<Accessor<string>>((d: () => void): Accessor<string> => createMemo<string>((): string => {
			runs += 1;
			return item.dirty() ? "dirty" : "clean";
		}));
		assert mark() == "clean" && runs == 1;
		const e = item.file.editor;
		e.select(single(0));
		e.replaceEach(["x"]);
		flush();
		e.replaceEach(["y"]);
		flush();
		e.select(single(3));
		flush();
		assert mark() == "dirty" && runs == 2;
		e.markSaved();
		flush();
		assert mark() == "clean" && runs == 3;
		dispose();
	}

	test "a tab with unsaved changes says which key saves them, as the platform writes it" {
		const said = (keys: KeyPlatform): string => {
			const [docs, dispose] = createRoot<[Documents, () => void]>((d: () => void): [Documents, () => void] => {
				setContext(KeysContext, keys);
				return documentsOver(filled(), [0]);
			});
			const _a = docs.bench.open("a.ms");
			docs.item("a.ms").file.editor.replaceSelections("x");
			docs.bench.close("a.ms");
			flush();
			const told = docs.item("a.ms").told();
			dispose();
			return told;
		};
		assert said(KeyPlatform.Apple).includes(": ⌘S saves them") && said(KeyPlatform.Other).includes(": ctrl+s saves them");
	}

	test "a jump reaches the item's reveal, and a closed file's item is gone" {
		const [docs, dispose] = documentsOver(filled(), [0]);
		const _a = docs.bench.open("a.ms");
		assert docs.bench.goToAt("b.ms", (doc: Document): int32 => 3) === null;
		flush();
		assert docs.item("b.ms").reveal() == 3;
		docs.bench.close("b.ms");
		assert docs.activeItem() !== null && (docs.activeItem() as Item).file.key == "a.ms";
		dispose();
	}

	test "a closed file's editor lets go of its text once its pane is gone" {
		const [docs, dispose] = documentsOver(filled(), [0]);
		const _a = docs.bench.open("a.ms");
		const editor = docs.item("a.ms").file.editor;
		docs.bench.close("a.ms");
		editor.replaceSelections("x");
		flush();
		let refused = false;
		try { editor.replaceSelections("y"); } catch (e) { refused = true; }
		assert refused && editor.doc.text() == "xalpha\n";
		dispose();
	}

	test "edits for files that are not open apply to each file's editor as one unsaved step" {
		const at = (line: int32, from: int32, to: int32, text: string): AwayEdit => ({
			range: { start: { line, character: from }, end: { line, character: to } },
			text,
		});
		const editors = [new Editor(new Document("alpha\n")), new Editor(new Document("bravo\n"))];
		const files: Away[] = [
			{ uri: "file:///p/a.ms", edits: [at(0, 0, 1, "A")] },
			{ uri: "file:///p/b.ms", edits: [at(0, 0, 1, "B"), at(0, 4, 5, "O")] },
		];
		assert acceptedElsewhere(editors, files) == 0 && editors[0].doc.text() == "Alpha\n" && editors[1].doc.text() == "BravO\n";
		assert editors[1].isDirty();
		editors[1].undo();
		assert editors[1].doc.text() == "bravo\n";
	}
}
