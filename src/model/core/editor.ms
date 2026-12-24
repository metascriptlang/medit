import { Anchor, Bias, Change, Document, Edit, mapOffset } from "./document";
import { changeUndoneBy } from "./edit";
import { Step } from "./history";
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

export struct Placed {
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
	private id: int32 = 0;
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
	private depth: int32 = 0;
	private pending: Edit[] = [];
	private pendingBefore: Selections = single(0);
	private placedAtBegin: Placed = { selections: single(0), oldest: 0, version: 0 };
	private group: string = "";
	private atCursors: boolean = true;
	private watchers: Map<int32, () => void> = new Map<int32, () => void>();
	private nextWatcher: int32 = 0;

	constructor(doc: Document) {
		this.doc = doc;
		this.id = doc.history.join({
			follow: (changes: Change[]): void => { this.follow(changes); },
			changed: (): void => { this.changed(); },
		});
	}

	close(): void {
		this.doc.history.refuseOpen("close");
		for (const r of this.autoclosed) {
			this.doc.release(r.from);
			this.doc.release(r.to);
		}
		this.autoclosed = [];
		this.doc.history.leave(this.id);
	}

	private follow(changes: Change[]): void {
		const wordwise = this.wordwiseNext !== null
			&& this.selections.sameSelections(this.wordwiseNext as Selections);
		const ranges = this.selections.ranges.map((s: Sel): Sel => {
			const from = mapThrough(s.start(), changes, Bias.Right);
			const to = s.isEmpty() ? from : Math.max(from, mapThrough(s.end(), changes, Bias.Left));
			const forward = s.anchor <= s.head;
			return { anchor: forward ? from : to, head: forward ? to : from, goal: s.goal };
		});
		const moved: Selections = { ranges, primary: this.selections.primary };
		const [kept, oldest] = moved.normalizedKeeping(this.oldest);
		this.selections = kept;
		this.oldest = oldest;
		if (wordwise) { this.wordwiseNext = kept; }
		this.keepAutoclosed();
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
		for (const [id, watcher] of [...this.watchers]) {
			if (this.watchers.has(id)) { watcher(); }
		}
	}

	select(next: Selections): void {
		if (this.depth == 0) { this.doc.history.refuseOpen("select"); }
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

	placed(): Placed {
		return { selections: this.selections, oldest: this.oldest, version: this.doc.version() };
	}

	private placedNow(p: Placed): Selections | null {
		const ranges: Sel[] = [];
		for (const s of p.selections.ranges) {
			const anchor = this.doc.offsetSince(p.version, s.anchor, Bias.Left);
			const head = this.doc.offsetSince(p.version, s.head, Bias.Left);
			if (anchor === null || head === null) { return null; }
			ranges.push({ anchor: anchor as int32, head: head as int32, goal: s.goal });
		}
		return { ranges, primary: p.selections.primary };
	}

	returnTo(p: Placed): void {
		const back = this.placedNow(p);
		if (back !== null) { this.select(back as Selections); }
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
		this.doc.history.refuseOpen("undoSelection");
		while (from.length > 0) {
			const p = from.pop();
			const moved = this.placedNow(p);
			if (moved === null) { continue; }
			const [kept, oldest] = (moved as Selections).normalizedKeeping(p.oldest);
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
			this.doc.history.open(this.id);
			this.pending = [];
			this.pendingBefore = this.selections;
			this.placedAtBegin = this.placed();
			this.group = "";
			this.atCursors = true;
		}
		this.depth += 1;
	}

	groupAs(name: string): void {
		if (this.depth == 0) { throw new Error("Editor.groupAs: no transaction is open"); }
		this.group = name;
	}

	awayFromCursors(): void {
		if (this.depth == 0) { throw new Error("Editor.awayFromCursors: no transaction is open"); }
		this.atCursors = false;
	}

	end(): void {
		if (this.depth == 0) { throw new Error("Editor.end: no transaction is open"); }
		this.depth -= 1;
		if (this.depth > 0) { return; }
		this.movedFrom(this.placedAtBegin);
		this.doc.history.close({
			id: this.doc.version(),
			by: this.id,
			atCursors: this.atCursors,
			edits: this.pending,
			before: this.pendingBefore,
			after: this.selections,
		}, this.group);
		if (this.pending.length > 0) { this.doc.history.tell(); } else { this.changed(); }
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

	markSaved(): void {
		this.doc.history.markSaved();
		this.doc.history.tell();
	}

	markUnsaved(): void {
		this.doc.history.markUnsaved();
		this.doc.history.tell();
	}

	isDirty(): boolean { return this.doc.history.isDirty(); }
	canUndo(): boolean { return this.doc.history.canUndo(); }
	canRedo(): boolean { return this.doc.history.canRedo(); }
	undo(): boolean { return this.travel(true); }
	redo(): boolean { return this.travel(false); }

	private travel(back: boolean): boolean {
		const was = this.placed();
		const turned = this.doc.history.travel(this.id, back, (e: Edit): Edit => this.doc.splice(e));
		if (turned === null) { return false; }
		const step = turned as Step;
		if (step.atCursors || step.by == this.id) {
			this.selections = step.after;
			if (this.oldest >= (step.after.ranges.length as int32)) { this.oldest = 0; }
			this.keepAutoclosed();
		} else {
			this.follow(step.edits.map(changeUndoneBy));
		}
		this.movedFrom(was);
		this.doc.history.tell();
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

test "a watcher may add and drop watchers of its own editor, itself included: one dropped before its turn is not called, one added hears the next edit" {
	const e = editorWith("", [0]);
	let heard: string[] = [];
	const hears = (name: string): () => void => (): void => { heard.push(name); };
	let dropFirst = (): void => {};
	let dropSecond = (): void => {};
	dropFirst = e.watch((): void => {
		heard.push("first");
		dropFirst();
		dropSecond();
		const _added = e.watch(hears("added"));
		const _addedText = e.watchText(hears("added text"));
	});
	dropSecond = e.watch(hears("second"));
	const _kept = e.watch(hears("kept"));
	e.replaceSelections("a");
	assert heard.join(",") == "first,kept";
	heard = [];
	e.replaceSelections("b");
	assert heard.join(",") == "kept,added,added text";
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

function pairOn(text: string, a: int32, b: int32): [Editor, Editor] {
	const doc = new Document(text);
	const first = new Editor(doc);
	const second = new Editor(doc);
	first.select(single(a));
	second.select(single(b));
	return [first, second];
}

test "undo from either of two editors gives the text before the newest edit, and redo puts it back" {
	const [a, b] = pairOn("abc", 3, 0);
	typed(a, "A");
	typed(b, "BB");
	assert a.doc.text() == "BBabcA";
	assert a.undo() && a.doc.text() == "abcA" && a.selections.ranges[0].head == 0;
	assert b.undo() && a.doc.text() == "abc" && !a.canUndo() && !b.canUndo();
	assert a.redo() && a.doc.text() == "abcA";
	assert a.redo() && a.doc.text() == "BBabcA" && !b.canRedo();
	assert b.undo();
	typed(b, "!");
	assert !a.redo() && a.doc.text() == "!abcA";
	assert a.undo() && b.undo() && a.doc.text() == "abc";
}

test "typing stays one step when another editor moves its cursor, and ends when it edits" {
	const [a, b] = pairOn("..", 0, 2);
	typed(a, "a");
	b.select(single(0));
	typed(a, "b");
	b.select(single(4));
	typed(b, "X");
	typed(a, "c");
	assert a.doc.text() == "abc..X";
	assert b.undo() && a.doc.text() == "ab..X";
	assert b.undo() && a.doc.text() == "ab..";
	assert b.undo() && a.doc.text() == "..";
}

test "another editor's cursors stay on their text through an edit, its undo and its redo" {
	const [a, b] = pairOn("one two three", 4, 0);
	const beside = (ranges: Sel[], text: string): string => {
		b.select({ ranges, primary: 0 });
		a.select({ ranges: [span(4, 7)], primary: 0 });
		a.replaceSelections(text);
		const at = (): string => b.selections.ranges.map((s: Sel): string => `${s.anchor}-${s.head}`).join(" ");
		const edited = at();
		assert a.undo();
		const undone = at();
		assert a.redo();
		const redone = at();
		assert a.undo() && a.doc.text() == "one two three";
		return `${edited} | ${undone} | ${redone}`;
	};
	assert beside([cursorAt(2), cursorAt(9)], "2") == "2-2 7-7 | 2-2 9-9 | 2-2 7-7";
	assert beside([span(0, 3), span(12, 8)], "2") == "0-3 10-6 | 0-3 12-8 | 0-3 10-6";
	assert beside([span(0, 13)], "2") == "0-11 | 0-13 | 0-11";
	assert beside([span(2, 6), span(9, 7)], "2") == "2-4 7-5 | 2-4 9-7 | 2-4 7-5";
	a.select({ ranges: [cursorAt(4), cursorAt(7)], primary: 0 });
	b.select({ ranges: [span(4, 7)], primary: 0 });
	a.replaceSelections("_");
	assert a.doc.text() == "one _two_ three" && b.selections.ranges[0].anchor == 5 && b.selections.ranges[0].head == 8;
	b.select(single(5));
	a.select(single(5));
	a.replaceSelections("new");
	assert b.selections.ranges[0].head == 8;
}

test "an edit that replaces more places than the document's log holds keeps the other editor's cursors" {
	const [a, b] = pairOn("ab ".repeat(400), 0, 1100);
	const edits: Edit[] = [];
	for (let i = 0; i < 400; i++) { edits.push({ from: i * 3, to: i * 3 + 2, text: "abcd" }); }
	a.begin();
	const _applied = a.change(edits);
	a.end();
	assert b.doc.changesSince(0) === null && b.selections.ranges[0].head == 366 * 5 + 4;
}

test "what one editor saves, edits or marks unsaved is so in the other, and each hears it" {
	const [a, b] = pairOn("ab", 0, 2);
	let moves = 0;
	const texts: string[] = [];
	const _all = b.watch((): void => { moves += 1; });
	const _text = b.watchText((): void => { texts.push(`${b.doc.text()} ${b.selections.ranges[0].head} ${b.isDirty()}`); });
	typed(a, "x");
	assert texts.join("|") == "xab 3 true" && moves == 1;
	a.select(single(2));
	assert moves == 1;
	a.markSaved();
	assert !b.isDirty() && moves == 2 && texts.length == 1;
	typed(b, "y");
	assert a.isDirty();
	assert a.undo() && !a.isDirty() && !b.isDirty();
	assert texts.join("|") == "xab 3 true|xaby 4 true|xab 3 false";
	b.markUnsaved();
	assert a.isDirty();
}

test "editors typing in turn undo and redo to the exact earlier texts from any of them" {
	let seed = 12345;
	const below = (n: int32): int32 => {
		seed = ((seed as int64 * 1103515245 + 12345) & 0x7fffffff) as int32;
		return (seed >> 8) % n;
	};
	for (let run = 0; run < 200; run++) {
		const doc = new Document("line one\nline two\nthree\n");
		const editors: Editor[] = [];
		for (let i = 0; i < 2 + run % 2; i++) { editors.push(new Editor(doc)); }
		const anyone = (): Editor => editors[below(editors.length as int32)];
		const texts: string[] = [doc.text()];
		for (let k = 0; k < 12; k++) {
			const e = anyone();
			const from = below(doc.length() + 1);
			if (below(3) > 0) { e.select({ ranges: [span(from, Math.min(doc.length(), from + below(5)))], primary: 0 }); }
			const version = doc.version();
			e.replaceSelections(["", "a", "bc", "\n", "long\nword"][below(5)]);
			if (doc.version() != version) { texts.push(doc.text()); }
			assert editors.every((o: Editor): boolean => o.selections.ranges.every((s: Sel): boolean => s.start() >= 0 && s.end() <= doc.length()));
		}
		for (let k = (texts.length as int32) - 2; k >= 0; k--) { assert anyone().undo() && doc.text() == texts[k]; }
		assert !anyone().canUndo();
		for (let k = 1; k < texts.length; k++) { assert anyone().redo() && doc.text() == texts[k]; }
	}
}

test "an edit made away from its editor's cursors leaves those of the editor that undoes it on their text" {
	const [a, b] = pairOn("one two three", 0, 8);
	a.begin();
	a.awayFromCursors();
	const _applied = a.change([{ from: 4, to: 7, text: "2" }]);
	a.end();
	assert b.selections.ranges[0].head == 6;
	assert b.undo() && b.doc.text() == "one two three" && b.selections.ranges[0].head == 8;
	assert a.redo() && a.selections.ranges[0].head == 0 && b.selections.ranges[0].head == 6;
}

function refusal(run: () => void): string {
	try { run(); } catch (err) { return (err as Error).message; }
	return "";
}

test "while one editor's transaction is open the others neither edit nor move, and go on once it ends" {
	const [a, b] = pairOn("abc", 1, 2);
	a.begin();
	a.replaceSelections("x");
	const open = ": a transaction is open";
	assert refusal((): void => { b.replaceSelections("y"); }) == "Editor.begin" + open;
	assert refusal((): void => { const _u = b.undo(); }) == "Editor.undo" + open;
	assert refusal((): void => { const _r = b.redo(); }) == "Editor.redo" + open;
	assert refusal((): void => { b.select(single(0)); }) == "Editor.select" + open;
	assert refusal((): void => { const _u = b.undoSelection(); }) == "Editor.undoSelection" + open;
	assert refusal((): void => { b.close(); }) == "Editor.close" + open;
	a.replaceSelections("y");
	a.end();
	b.replaceSelections("z");
	assert a.doc.text() == "axybzc" && a.undo() && a.undo() && a.doc.text() == "abc";
}

test "a closed editor hears nothing and is refused its edits, and what it did is undone and redone by the one left" {
	const [a, b] = pairOn("abc", 3, 0);
	let heard = 0;
	const _stop = a.watch((): void => { heard += 1; });
	typed(a, "A");
	a.close();
	a.close();
	assert heard == 1 && b.undo() && b.doc.text() == "abc" && b.redo() && b.doc.text() == "abcA";
	typed(b, "B");
	assert heard == 1 && b.doc.text() == "abcAB";
	const closed = ": this editor was closed";
	assert refusal((): void => { typed(a, "x"); }) == "Editor.begin" + closed;
	assert refusal((): void => { const _u = a.undo(); }) == "Editor.undo" + closed;
	a.markSaved();
	assert !b.isDirty() && b.undo() && b.undo() && b.doc.text() == "abc";
}

test "a watcher may open and close editors of the document it hears an edit of" {
	const [a, b] = pairOn("ab", 0, 2);
	const heard: string[] = [];
	const made: Editor[] = [];
	const _first = a.watchText((): void => {
		heard.push(`a ${a.doc.text()}`);
		b.close();
		made.push(new Editor(a.doc));
		const _new = made[made.length - 1].watchText((): void => { heard.push(`new ${a.doc.text()}`); });
	});
	const _second = b.watchText((): void => { heard.push("b"); });
	typed(a, "x");
	assert heard.join("|") == "a xab" && made[0].undo();
	assert heard.join("|") == "a xab|a ab|new ab" && made.length == 2;
}

let released = 0;
class Held { size: int32 = 1; }
function onDestroy(this h: Held): void { released += 1; }

function editsAndCloses(doc: Document): void {
	const e = new Editor(doc);
	const held = new Held();
	const _stop = e.watch((): void => { held.size += 1; });
	typed(e, "x");
	e.close();
}

test "a step does not keep the closed editor that made it, nor what heard it" {
	const doc = new Document("ab");
	const left = new Editor(doc);
	editsAndCloses(doc);
	assert released == 1 && left.undo() && doc.text() == "ab" && left.redo() && doc.text() == "xab";
}
