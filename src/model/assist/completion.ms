import { Bias, Document, Edit } from "../core/document";
import { Editor } from "../core/editor";
import { edited, overlaps } from "../core/lateEdits";
import { Sel, cursorAt, end, primaryRange, start } from "../core/selection";
import { indentEnd, isWordByte } from "../core/motion";

// Offsets in `replaceFrom`, `replaceTo` and `insertTo` name the document at version `at`, and
// those in `extra` the document at version `extraAt`, so the menu can map them onto the text
// as it is when the completion is accepted.
export struct Completion {
	label: string;
	detail: string;
	documentation: string;
	filterText: string;
	sortText: string | null;
	kind: int32;
	deprecated: boolean;
	newText: string;
	replaceFrom: int32;
	replaceTo: int32;
	insertTo: int32 | null;
	at: int32;
	extra: Edit[];
	extraAt: int32;
	resolved: boolean;
	raw: string;
	asIs: boolean;
}

export struct Choice {
	index: int32;
	positions: int32[];
}

// The word typed so far before `offset`, or null when the byte before it is no word byte.
export function queryAt(doc: Document, offset: int32): string | null {
	let from = offset;
	while (from > 0 && isWordByte(doc.byteAt(from - 1))) { from -= 1; }
	return from < offset ? doc.slice(from, offset) : null;
}

// The range the completion replaces at `cursor`, offsets as the document is now. Unless
// `replace` decides it, the word after the cursor is replaced when the label ends with it,
// so completing inside a word does not leave its tail behind.
export function chosenRange(doc: Document, c: Completion, cursor: int32, replace: boolean | null): [int32, int32] | null {
	const from = doc.offsetSince(c.at, c.replaceFrom, Bias.Left);
	const replaceTo = doc.offsetSince(c.at, c.replaceTo, Bias.Right);
	if (from === null || replaceTo === null) { return null; }
	let to = replaceTo as int32;
	if (c.insertTo !== null) {
		const insertTo = doc.offsetSince(c.at, c.insertTo as int32, Bias.Right);
		if (insertTo === null) { return null; }
		const whole = replace !== null ? replace as boolean
			: to > cursor ? c.label.toLowerCase().endsWith(doc.slice(cursor, to).toLowerCase()) : true;
		if (!whole) { to = insertTo as int32; }
	}
	return [from as int32, Math.max(to, cursor)];
}

function indentedAt(e: Editor, text: string, at: int32): string {
	if (text.byteIndexOf("\n") < 0) { return text; }
	const line = e.doc.lineOf(at);
	const indent = e.doc.slice(e.doc.lineStart(line), Math.min(e.doc.indentEnd(line), at));
	const lines = text.split("\n");
	for (let k = 1; k < (lines.length as int32); k++) {
		let tabs = 0;
		while (tabs < lines[k].byteLength && lines[k].byteAt(tabs) == "\t".code) { tabs += 1; }
		const body = lines[k].byteSlice(tabs, lines[k].byteLength);
		lines[k] = body.byteLength == 0 && tabs == 0 ? "" : indent + e.indent.repeat(tabs) + body;
	}
	return lines.join("\n");
}

struct Placed {
	edit: Edit;
	caret: int32;
}

// Applies the completion at every cursor: the primary one replaces `chosenRange`, and another
// takes the same text before and after it when it has that text too. Returns the number of the
// server's extra edits left out because they overlap the completion, or null when the
// completion's offsets name a version the document no longer remembers.
export function accept(e: Editor, c: Completion, replace: boolean | null, group: string): int32 | null {
	const doc = e.doc;
	const primary = e.selections.primaryRange();
	const range = chosenRange(doc, c, primary.head, replace);
	if (range === null) { return null; }
	const [from, to] = range as [int32, int32];
	const lookbehind = Math.max(0, primary.start() - from);
	const lookahead = Math.max(0, to - primary.end());
	const old = doc.slice(from, to);
	const prefix = old.byteSlice(0, Math.max(0, (old.byteLength as int32) - lookahead));
	const suffix = old.byteSlice(Math.min(lookbehind, old.byteLength as int32), old.byteLength);
	const placed: Placed[] = [];
	let lastTo = 0;
	for (let i = 0; i < (e.selections.ranges.length as int32); i++) {
		const s = e.selections.ranges[i];
		let r: [int32, int32] = i == e.selections.primary ? [from, to] : [s.start(), s.end()];
		if (i != e.selections.primary) {
			const before = r[0] - lookbehind;
			const prefixEnd = before + (prefix.byteLength as int32);
			if (before >= lastTo && prefixEnd <= doc.length() && doc.slice(before, prefixEnd) == prefix) {
				r = [before, r[1]];
				const after = r[1] + (suffix.byteLength as int32);
				if (after <= doc.length() && doc.slice(r[1], after) == suffix) { r = [r[0], r[1] + lookahead]; }
			}
		}
		placed.push({ edit: { from: r[0], to: r[1], text: c.asIs ? c.newText : indentedAt(e, c.newText, r[0]) }, caret: -1 });
		lastTo = r[1];
	}
	let skipped = 0;
	const extras: Edit[] = [];
	for (const x of c.extra) {
		const now = edited(doc, c.extraAt, x);
		const clear = now !== null && !placed.some((p: Placed): boolean => overlaps(now as Edit, p.edit))
			&& !extras.some((o: Edit): boolean => overlaps(now as Edit, o));
		if (clear) { extras.push(now as Edit); } else { skipped += 1; }
	}
	const all: Edit[] = placed.map((p: Placed): Edit => p.edit).concat(extras);
	const order: int32[] = [];
	for (let k = 0; k < (all.length as int32); k++) { order.push(k); }
	order.sort((a: int32, b: int32) => all[a].from != all[b].from ? all[a].from - all[b].from : a - b);
	e.begin();
	e.groupAs(group);
	const applied = e.change(order.map((k: int32): Edit => all[k]));
	const carets: Sel[] = placed.map((p: Placed): Sel => cursorAt(0));
	for (let j = 0; j < (order.length as int32); j++) {
		if (order[j] < (placed.length as int32)) { carets[order[j]] = cursorAt(applied[j].from + applied[j].inserted); }
	}
	e.select({ ranges: carets, primary: e.selections.primary });
	e.end();
	return skipped;
}

when (testBuild) {
	import { single } from "../core/selection";
	import { acceptLater } from "../core/lateEdits";

	export function completionItem(label: string, sortText: string | null = null, kind: int32 = 0): Completion {
		return {
			label, detail: "", documentation: "", filterText: label, sortText, kind, deprecated: false,
			newText: label, replaceFrom: 0, replaceTo: 0, insertTo: null, at: 0, extra: [], extraAt: 0,
			resolved: true, raw: "", asIs: false,
		};
	}

	test "the query is the word before the cursor" {
		const d = new Document("console.lo x");
		assert queryAt(d, 10) == "lo";
		assert queryAt(d, 8) === null;
		assert queryAt(d, 12) == "x";
	}

	test "accepting replaces the typed word, and the tail too when the label ends with it" {
		const d = new Document("let v = con.x; conole");
		const e = new Editor(d);
		e.select(single(11));
		const c: Completion = { ...completionItem("console", null, 6), replaceFrom: 8, replaceTo: 11, insertTo: 11 };
		const _typed = d.splice({ from: 11, to: 11, text: "s" });
		e.select(single(12));
		assert accept(e, c, null, "completion 1") == 0;
		assert d.slice(0, d.length()) == "let v = console.x; conole";
		assert e.selections.primaryRange().head == 15;
		e.select(single(22));
		const tail: Completion = { ...completionItem("console", null, 6), at: d.version(), replaceFrom: 19, replaceTo: 25, insertTo: 22 };
		assert accept(e, tail, null, "completion 2") == 0;
		assert d.slice(19, d.length()) == "console";
		assert e.undo() && d.slice(19, d.length()) == "conole";
	}

	test "a completion of several lines takes the indent of its line and the document's indent unit, unless asked as is" {
		const d = new Document("\tif (x) ");
		const e = new Editor(d);
		e.indent = "  ";
		e.select(single(8));
		const block: Completion = { ...completionItem("{}", null, 15), newText: "{\n\tbody;\n\n}", replaceFrom: 8, replaceTo: 8, insertTo: 8 };
		assert accept(e, block, null, "completion 1") == 0;
		assert d.text() == "\tif (x) {\n\t  body;\n\n\t}";
		assert e.undo();
		const kept: Completion = { ...block, asIs: true };
		assert accept(e, kept, null, "completion 2") == 0;
		assert d.text() == "\tif (x) {\n\tbody;\n\n}";
	}

	test "every cursor with the same typed prefix takes the completion, and late extra edits join its undo step" {
		const d = new Document("co\nco\nx");
		const e = new Editor(d);
		e.select({ ranges: [cursorAt(2), cursorAt(5), cursorAt(7)], primary: 0 });
		const c: Completion = { ...completionItem("const", null, 14), replaceFrom: 0, replaceTo: 2, insertTo: 2 };
		assert accept(e, c, null, "completion 3") == 0;
		assert d.slice(0, d.length()) == "const\nconst\nxconst";
		assert e.selections.ranges[1].head == 11;
		const v = d.version();
		assert acceptLater(e, [{ from: 0, to: 0, text: "import x;\n" }], v, "completion 3") == 0;
		assert d.slice(0, 16) == "import x;\nconst\n" && e.selections.ranges[0].head == 15;
		assert e.undo() && d.slice(0, d.length()) == "co\nco\nx";
	}
}
