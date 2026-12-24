import { Anchor, Bias, Change, Document, Edit, mapOffset } from "./document";
import { BlockComment, DocComment } from "./language";
import {
	Sel,
	Selections,
	cursorAt,
	normalizedKeeping,
	sameSelections,
	single,
	span,
} from "./selection";

const SELECTION_HISTORY: int32 = 1024;

export struct Step {
	id: int32;
	edits: Edit[];
	before: Selections;
	after: Selections;
}

struct Placed {
	selections: Selections;
	oldest: int32;
	version: int32;
}

struct Autoclosed {
	from: Anchor;
	to: Anchor;
	open: string;
	close: string;
}

export function mapThrough(offset: int32, changes: Span<Change>, bias: Bias): int32 {
	let at = offset;
	for (const c of changes) { at = mapOffset(at, c, bias); }
	return at;
}

export class Editor {
	doc: Document;
	selections: Selections = single(0);
	private oldest: int32 = 0;
	private placedBefore: Vec<Placed> = [];
	private placedAfter: Vec<Placed> = [];
	caseSensitive: boolean = false;
	lineComment: string | null = null;
	blockComment: BlockComment | null = null;
	docComment: DocComment | null = null;
	indent: string = "\t";
	trimOnSave: boolean = true;
	finalNewlineOnSave: boolean = true;
	private autoclosed: Autoclosed[] = [];
	wordwiseNext: Selections | null = null;
	private undos: Vec<Step> = [];
	private redos: Vec<Step> = [];
	private depth: int32 = 0;
	private pending: Edit[] = [];
	private pendingBefore: Selections = single(0);
	private placedAtBegin: Placed = { selections: single(0), oldest: 0, version: 0 };
	private group: string = "";
	private lastGroup: string = "";
	private steps: int32 = 0;
	private savedStep: int32 = 0;
	private watchers: Map<int32, () => void> = new Map<int32, () => void>();
	private nextWatcher: int32 = 0;

	constructor(doc: Document) {
		this.doc = doc;
	}

	watch(handler: () => void): () => void {
		const id = this.nextWatcher;
		this.nextWatcher += 1;
		this.watchers.set(id, handler);
		return (): void => { this.watchers.delete(id); };
	}

	watchText(handler: () => void): () => void {
		let heard = this.doc.version();
		return this.watch((): void => {
			if (this.doc.version() == heard) { return; }
			heard = this.doc.version();
			handler();
		});
	}

	private changed(): void {
		for (const w of this.watchers.values()) { w(); }
	}

	select(next: Selections): void {
		for (const s of next.ranges) {
			if (s.start() < 0 || s.end() > this.doc.length()) {
				throw new Error(
					`Editor.select: ${s.anchor}..${s.head} is outside 0..${this.doc.length()}`,
				);
			}
		}
		const follows = next.ranges.length >= this.selections.ranges.length ? this.oldest : 0;
		const [kept, oldest] = next.normalizedKeeping(follows);
		const was = this.placed();
		this.selections = kept;
		this.oldest = oldest;
		this.keepAutoclosed();
		if (this.depth == 0) {
			this.movedFrom(was);
			this.changed();
		}
	}

	private movedFrom(was: Placed): void {
		if (was.selections.sameSelections(this.selections)) { return; }
		this.place(this.placedBefore, was);
		this.placedAfter = [];
	}

	oldestRange(): Sel { return this.selections.ranges[this.oldest]; }

	undoSelection(): boolean { return this.travelPlaces(this.placedBefore, this.placedAfter); }
	redoSelection(): boolean { return this.travelPlaces(this.placedAfter, this.placedBefore); }

	private placed(): Placed {
		return { selections: this.selections, oldest: this.oldest, version: this.doc.version() };
	}

	private place(ref stack: Vec<Placed>, p: Placed): void {
		const top = stack.length - 1;
		if (top >= 0 && stack[top].version == p.version &&
			stack[top].selections.sameSelections(p.selections)) {
			return;
		}
		if ((stack.length as int32) == SELECTION_HISTORY) { stack.shift(); }
		stack.push(p);
	}

	private travelPlaces(ref from: Vec<Placed>, ref into: Vec<Placed>): boolean {
		if (this.depth > 0) { throw new Error("Editor.undoSelection: a transaction is open"); }
		while (from.length > 0) {
			const p = from.pop();
			const ranges: Sel[] = [];
			for (const s of p.selections.ranges) {
				const anchor = this.doc.offsetSince(p.version, s.anchor, Bias.Left);
				const head = this.doc.offsetSince(p.version, s.head, Bias.Left);
				if (anchor === null || head === null) { break; }
				ranges.push({ anchor: anchor as int32, head: head as int32, goal: s.goal });
			}
			if (ranges.length < p.selections.ranges.length) { continue; }
			const mapped: Selections = { ranges, primary: p.selections.primary };
			const [kept, oldest] = mapped.normalizedKeeping(p.oldest);
			if (kept.sameSelections(this.selections)) { continue; }
			this.place(into, this.placed());
			this.selections = kept;
			this.oldest = oldest;
			this.keepAutoclosed();
			this.changed();
			return true;
		}
		return false;
	}

	rememberAutoclosed(inside: int32, open: string, close: string): void {
		this.autoclosed.push({
			from: this.doc.anchor(inside, Bias.Left),
			to: this.doc.anchor(inside, Bias.Right),
			open,
			close,
		});
	}

	isAutoclosedAt(at: int32, close: string): boolean {
		for (const r of this.autoclosed) {
			if (this.doc.resolve(r.to) == at && r.close == close) { return true; }
		}
		return false;
	}

	isAutoclosedFrom(at: int32, open: string): boolean {
		for (const r of this.autoclosed) {
			if (this.doc.resolve(r.from) == at && r.open == open) { return true; }
		}
		return false;
	}

	private keepAutoclosed(): void {
		const kept: Autoclosed[] = [];
		for (const r of this.autoclosed) {
			const from = this.doc.resolve(r.from);
			const to = this.doc.resolve(r.to);
			const opener = from - r.open.byteLength;
			const closer = to + r.close.byteLength;
			const whole = opener >= 0 && closer <= this.doc.length() && from <= to
				&& this.doc.slice(opener, from) == r.open && this.doc.slice(to, closer) == r.close;
			const held = this.selections.ranges.some(
				(s: Sel): boolean => s.start() >= from && s.end() <= to,
			);
			if (whole && held) { kept.push(r); }
			else {
				this.doc.release(r.from);
				this.doc.release(r.to);
			}
		}
		this.autoclosed = kept;
	}

	begin(): void {
		if (this.depth == 0) {
			this.pending = [];
			this.pendingBefore = this.selections;
			this.placedAtBegin = this.placed();
			this.group = "";
		}
		this.depth += 1;
	}

	groupAs(name: string): void {
		if (this.depth == 0) { throw new Error("Editor.groupAs: no transaction is open"); }
		this.group = name;
	}

	end(): void {
		if (this.depth == 0) { throw new Error("Editor.end: no transaction is open"); }
		this.depth -= 1;
		if (this.depth > 0) { return; }
		this.movedFrom(this.placedAtBegin);
		if (this.pending.length > 0) { this.recordStep(); }
		this.changed();
	}

	private recordStep(): void {
		const last = this.undos.length - 1;
		if (this.group != "" && this.group == this.lastGroup && last >= 0 &&
			this.undos[last].after.sameSelections(this.pendingBefore)) {
			for (const e of this.pending) { this.undos[last].edits.push(e); }
			this.undos[last].after = this.selections;
		} else {
			this.steps += 1;
			this.undos.push({
				id: this.steps,
				edits: this.pending,
				before: this.pendingBefore,
				after: this.selections,
			});
		}
		this.lastGroup = this.group;
		this.redos = [];
	}

	change(edits: Readonly<Span<Edit>>): Change[] {
		if (this.depth == 0) {
			throw new Error("Editor.change: an edit needs an open transaction");
		}
		const applied: Change[] = [];
		let delta = 0;
		let lastTo = 0;
		for (const e of edits) {
			if (e.from < lastTo || e.from > e.to) {
				throw new Error(`Editor.change: edit ${e.from}..${e.to} overlaps the one before` +
					" or runs backwards");
			}
			lastTo = e.to;
			const from = e.from + delta;
			const to = e.to + delta;
			const inverse = this.doc.splice({ from, to, text: e.text });
			const inserted = inverse.to - inverse.from;
			this.pending.push(inverse);
			applied.push({ from, removed: to - from, inserted });
			delta += inserted - (to - from);
		}
		return applied;
	}

	replaceEach(texts: Readonly<Span<string>>): void {
		const ranges = this.selections.ranges;
		if (texts.length != ranges.length) {
			throw new Error(
				`Editor.replaceEach: ${texts.length} texts for ${ranges.length} selections`,
			);
		}
		const edits: Edit[] = [];
		for (let i = 0; i < texts.length; i++) {
			const s = ranges[i];
			edits.push({ from: s.start(), to: s.end(), text: texts[i] });
		}
		this.begin();
		const applied = this.change(edits);
		const next: Sel[] = [];
		for (const c of applied) { next.push(cursorAt(c.from + c.inserted)); }
		this.selections = { ranges: next, primary: this.selections.primary };
		this.keepAutoclosed();
		this.end();
	}

	replaceSelections(text: string): void {
		const texts: string[] = [];
		for (const _s of this.selections.ranges) { texts.push(text); }
		this.replaceEach(texts);
	}

	private topStep(): int32 {
		return this.undos.length == 0 ? 0 : this.undos[this.undos.length - 1].id;
	}

	markSaved(): void {
		this.savedStep = this.topStep();
		this.lastGroup = "";
		this.changed();
	}

	markUnsaved(): void {
		this.savedStep = -1;
		this.changed();
	}

	isDirty(): boolean { return this.topStep() != this.savedStep; }

	canUndo(): boolean { return this.undos.length > 0; }
	canRedo(): boolean { return this.redos.length > 0; }
	undo(): boolean { return this.travel(this.undos, this.redos, "undo"); }
	redo(): boolean { return this.travel(this.redos, this.undos, "redo"); }

	private travel(ref from: Vec<Step>, ref into: Vec<Step>, who: string): boolean {
		if (this.depth > 0) { throw new Error(`Editor.${who}: a transaction is open`); }
		if (from.length == 0) { return false; }
		const step = from.pop();
		const was = this.placed();
		const inverses: Edit[] = [];
		for (let i = step.edits.length - 1; i >= 0; i--) {
			inverses.push(this.doc.splice(step.edits[i]));
		}
		into.push({ id: step.id, edits: inverses, before: step.after, after: step.before });
		this.selections = step.before;
		if (this.oldest >= (step.before.ranges.length as int32)) { this.oldest = 0; }
		this.keepAutoclosed();
		this.movedFrom(was);
		this.lastGroup = "";
		this.changed();
		return true;
	}
}

function editorWith(text: string, cursors: Span<int32>): Editor {
	const e = new Editor(new Document(text));
	const ranges: Sel[] = [];
	for (const c of cursors) { ranges.push(cursorAt(c)); }
	e.select({ ranges, primary: 0 });
	return e;
}

function typed(e: Editor, text: string): void {
	e.begin();
	e.groupAs("type");
	e.replaceSelections(text);
	e.end();
}

test "typing at several cursors inserts at each and moves each cursor" {
	const e = editorWith("ab\ncd\nef", [1, 4, 7]);
	e.replaceSelections("X");
	assert e.doc.text() == "aXb\ncXd\neXf";
	assert e.selections.ranges[0].head == 2;
	assert e.selections.ranges[1].head == 6;
	assert e.selections.ranges[2].head == 10;
}

test "inserted CRLF lands as LF and later cursors shift by what landed" {
	const e = editorWith("ab\ncd", [1, 4]);
	e.replaceSelections("X\r\nY");
	assert e.doc.text() == "aX\nYb\ncX\nYd";
	assert e.selections.ranges[0].head == 4;
	assert e.selections.ranges[1].head == 10;
}

test "typing over selections replaces each range" {
	const e = editorWith("one two three", [0]);
	e.select({ ranges: [span(0, 3), span(8, 13)], primary: 0 });
	e.replaceSelections("1");
	assert e.doc.text() == "1 two 1";
	assert e.selections.ranges[1].head == 7;
}

test "one multi-cursor keystroke is one undo step" {
	const e = editorWith("ab\ncd", [1, 4]);
	e.replaceSelections("XY");
	e.replaceSelections("Z");
	assert e.doc.text() == "aXYZb\ncXYZd";
	assert e.undo();
	assert e.doc.text() == "aXYb\ncXYd";
	assert e.undo();
	assert e.doc.text() == "ab\ncd";
	assert e.selections.ranges[1].head == 4;
	assert !e.undo();
}

test "redo replays what undo took back, and a new edit clears redo" {
	const e = editorWith("abc", [3]);
	e.replaceSelections("d");
	assert e.undo();
	assert e.redo();
	assert e.doc.text() == "abcd";
	assert e.selections.ranges[0].head == 4;
	assert e.undo();
	e.replaceSelections("!");
	assert !e.canRedo();
	assert e.doc.text() == "abc!";
}

test "undo and redo restore each side's selections, round after round" {
	const e = editorWith("ab", [1]);
	e.replaceSelections("X");
	e.select(single(0));
	e.replaceSelections("Y");
	for (let round = 0; round < 2; round++) {
		assert e.undo();
		assert e.selections.ranges[0].head == 0;
		assert e.undo();
		assert e.selections.ranges[0].head == 1;
		assert e.doc.text() == "ab";
		assert e.redo();
		assert e.selections.ranges[0].head == 2;
		assert e.redo();
		assert e.selections.ranges[0].head == 1;
		assert e.doc.text() == "YaXb";
	}
}

test "nested transactions make one step" {
	const e = editorWith("", [0]);
	e.begin();
	e.replaceSelections("a");
	e.replaceSelections("b");
	e.end();
	assert e.doc.text() == "ab";
	assert e.undo();
	assert e.doc.text() == "";
	assert !e.canUndo();
}

test "an edit outside a transaction is refused" {
	const e = editorWith("abc", [0]);
	let refused = false;
	try { const _c = e.change([{ from: 0, to: 1, text: "" }]); } catch (err) { refused = true; }
	assert refused;
}

test "typing in one place coalesces into one step until the cursor moves" {
	const e = editorWith("", [0]);
	typed(e, "a");
	typed(e, "b");
	typed(e, "c");
	e.select(single(1));
	typed(e, "X");
	assert e.doc.text() == "aXbc";
	assert e.undo();
	assert e.doc.text() == "abc";
	assert e.undo();
	assert e.doc.text() == "";
	assert e.selections.ranges[0].head == 0;
}

test "the editor is clean at the step it was saved at, through undo and redo" {
	const e = editorWith("", [0]);
	assert !e.isDirty();
	typed(e, "a");
	assert e.isDirty();
	e.markSaved();
	assert !e.isDirty();
	typed(e, "b");
	assert e.isDirty();
	assert e.undo();
	assert !e.isDirty();
	assert e.undo();
	assert e.isDirty();
	assert e.redo();
	assert !e.isDirty();
	assert e.undo();
	typed(e, "c");
	assert e.isDirty();
	assert e.undo();
	assert e.isDirty();
}

test "the oldest range keeps its age through added ranges, moves and merges" {
	const e = editorWith("abcdefghij", [6]);
	e.select({ ranges: [cursorAt(6), cursorAt(2)], primary: 1 });
	e.select({ ranges: [cursorAt(2), cursorAt(6), cursorAt(9)], primary: 2 });
	assert e.oldestRange().head == 6;
	e.select({ ranges: [cursorAt(3), cursorAt(7), cursorAt(10)], primary: 2 });
	assert e.oldestRange().head == 7;
	e.select({ ranges: [span(3, 8), cursorAt(7), cursorAt(10)], primary: 2 });
	assert e.oldestRange().anchor == 3 && e.oldestRange().head == 8;
	e.select(single(0));
	assert e.oldestRange().head == 0;
}

test "selection undo walks back through moves and edits, follows the text and leaves it alone" {
	const e = editorWith("one two three", [0]);
	e.select(single(4));
	e.select({ ranges: [span(8, 13)], primary: 0 });
	typed(e, "3");
	assert e.doc.text() == "one two 3";
	assert e.undoSelection();
	assert e.selections.ranges[0].anchor == 8 && e.selections.ranges[0].head == 9;
	assert e.undoSelection();
	assert e.selections.ranges[0].head == 4;
	assert e.doc.text() == "one two 3";
	assert e.undoSelection();
	assert e.selections.ranges[0].head == 0;
	assert !e.undoSelection();
	assert e.redoSelection();
	assert e.redoSelection();
	assert e.redoSelection();
	assert e.selections.ranges[0].head == 9 && e.selections.ranges[0].anchor == 9;
	assert !e.redoSelection();
	assert e.undoSelection();
	e.select(single(1));
	assert !e.redoSelection();
}

test "a watcher hears once per edit, move, undo and save, and stops when it lets go" {
	const e = editorWith("ab", [0]);
	let heard = 0;
	const stop = e.watch((): void => { heard += 1; });
	typed(e, "x");
	assert heard == 1;
	e.select(single(2));
	assert heard == 2;
	assert e.undo();
	assert heard == 3;
	e.markSaved();
	assert heard == 4;
	stop();
	typed(e, "y");
	assert heard == 4;
}

test "a text watcher hears once per edit, undo and redo whatever its cursors, and not a move or a save" {
	const e = editorWith("ab\ncd\nef", [1, 4, 7]);
	const heard: string[] = [];
	const stop = e.watchText((): void => {
		heard.push(`${e.doc.version()} ${e.doc.text()} ${e.selections.ranges[2].head} ${e.isDirty()}`);
	});
	typed(e, "X");
	assert heard.length == 1 && heard[0] == "3 aXb\ncXd\neXf 10 true";
	e.select({ ranges: [cursorAt(0), cursorAt(1), cursorAt(2)], primary: 0 });
	e.markSaved();
	e.markUnsaved();
	assert heard.length == 1;
	assert e.undo();
	assert heard.length == 2 && heard[1] == "6 ab\ncd\nef 7 true";
	assert e.redo();
	assert heard.length == 3 && heard[2].startsWith("9 aXb\ncXd\neXf 10");
	stop();
	typed(e, "Y");
	assert heard.length == 3;
}

test "a text watcher that edits or lets go inside the call leaves one undo step per edit and the others hearing" {
	const e = editorWith("ab", [2]);
	const heard: string[] = [];
	let stopFirst = (): void => {};
	stopFirst = e.watchText((): void => {
		stopFirst();
		e.replaceSelections("!");
	});
	const _stop = e.watchText((): void => { heard.push(e.doc.text()); });
	e.replaceSelections("c");
	assert e.doc.text() == "abc!" && heard.join(",") == "abc!";
	e.replaceSelections("d");
	assert heard.join(",") == "abc!,abc!d";
	assert e.undo() && e.doc.text() == "abc!";
	assert e.undo() && e.doc.text() == "abc";
	assert e.undo() && e.doc.text() == "ab" && !e.canUndo();
}

test "edits at several places shift by what came before" {
	const e = editorWith("0123456789", [0]);
	e.begin();
	const applied = e.change([
		{ from: 1, to: 3, text: "" },
		{ from: 5, to: 5, text: "abc" },
		{ from: 8, to: 9, text: "Z" },
	]);
	e.end();
	assert e.doc.text() == "034abc567Z9";
	assert applied[1].from == 3;
	assert mapThrough(9, applied, Bias.Left) == 10;
}
