import { Bias, Document, Edit } from "../model/core/document";
import { Editor, mapThrough } from "../model/core/editor";
import { indentEnd } from "../model/core/motion";
import { BlockComment } from "../model/core/language";
import { Sel, cursorAt, end, isEmpty, span, start } from "../model/core/selection";
import { CommandTable, Context } from "./context";
import { linesOf, reselect } from "./shared";

export function commentRange(doc: Document, line: int32, marker: string): Sel {
	const from = indentEnd(doc, line);
	const bare = marker.trimEnd();
	const end = doc.lineEnd(line);
	if (from + bare.byteLength > end || doc.slice(from, from + bare.byteLength) != bare) {
		return cursorAt(from);
	}
	let to = from + bare.byteLength;
	for (let k = bare.byteLength; k < marker.byteLength && to < end; k++) {
		if (doc.byteAt(to) != marker.byteAt(k)) { break; }
		to += 1;
	}
	return span(from, to);
}

function toggleComments(e: Editor, cx: Context): void {
	if (e.lineComment === null) { return; }
	const marker = e.lineComment as string;
	const doc = e.doc;
	const edits: Edit[] = [];
	let lastLine = -1;
	for (const s of e.selections.ranges) {
		const [lineFirst, last] = linesOf(doc, s);
		const first = lineFirst == lastLine ? lineFirst + 1 : lineFirst;
		lastLine = last;
		if (first > last) { continue; }
		const ranges: Sel[] = [];
		let commented = 0;
		let uncommented = 0;
		for (let line = first; line <= last; line++) {
			const r = commentRange(doc, line, marker);
			const blank = first < last && indentEnd(doc, line) == doc.lineEnd(line);
			if (!blank) {
				if (r.isEmpty()) { uncommented += 1; } else { commented += 1; }
			}
			ranges.push(r);
		}
		if (uncommented == 0 && commented > 0) {
			for (const r of ranges) { edits.push({ from: r.start(), to: r.end(), text: "" }); }
			continue;
		}
		let column = ranges[0].start() - doc.lineStart(first);
		for (let line = first; line <= last; line++) {
			column = Math.min(column, ranges[line - first].start() - doc.lineStart(line));
		}
		for (let line = first; line <= last; line++) {
			const at = doc.lineStart(line) + column;
			edits.push({ from: at, to: at, text: marker });
		}
	}
	if (edits.length == 0) { return; }
	e.begin();
	const applied = e.change(edits);
	reselect(e, (s: Sel): Sel => {
		const start = mapThrough(s.start(), applied, Bias.Right);
		const end = s.isEmpty() ? start : Math.max(start, mapThrough(s.end(), applied, Bias.Left));
		return s.anchor <= s.head ? span(start, end) : span(end, start);
	});
	e.end();
}

struct CommentMarks {
	openFrom: int32;
	openTo: int32;
	closeFrom: int32;
	closeTo: int32;
}

function blockCommentAround(
	doc: Document,
	s: Sel,
	open: string,
	close: string,
): CommentMarks | null {
	const base = doc.lineStart(doc.lineOf(s.start()));
	const region = doc.slice(base, doc.lineEnd(doc.lineOf(s.end())));
	const start = s.start() - base;
	const end = s.end() - base;
	if (end < open.byteLength) { return null; }
	const opener = region.byteLastIndexOf(open, end - open.byteLength);
	if (opener < 0) { return null; }
	const closer = region.byteIndexOf(close, opener + open.byteLength);
	if (closer < 0) { return null; }
	const closed = closer + close.byteLength;
	const surrounds = opener <= start && closed >= end && start < closed;
	const holds = start <= opener && closed <= end &&
		region.byteSlice(start, opener).trim() == "" && region.byteSlice(closed, end).trim() == "";
	if (!surrounds && !holds) { return null; }
	let openTo = opener + open.byteLength;
	if (openTo < region.byteLength && region.byteAt(openTo) == " ".code) { openTo += 1; }
	let closeFrom = closer;
	if (closeFrom > openTo && region.byteAt(closeFrom - 1) == " ".code) { closeFrom -= 1; }
	return {
		openFrom: base + opener,
		openTo: base + openTo,
		closeFrom: base + closeFrom,
		closeTo: base + closed,
	};
}

function toggleBlockComments(e: Editor, cx: Context): void {
	if (e.blockComment === null) { return; }
	const marks = e.blockComment as BlockComment;
	const doc = e.doc;
	const ranges = e.selections.ranges;
	const edits: Edit[] = [];
	const wrapAt: int32[] = [];
	let lastTo = 0;
	for (const s of ranges) {
		const found = blockCommentAround(doc, s, marks.open.trimEnd(), marks.close.trimStart());
		const from = found !== null ? (found as CommentMarks).openFrom : s.start();
		wrapAt.push(found === null && from >= lastTo ? edits.length : -1);
		if (from < lastTo) { continue; }
		if (found !== null) {
			const m = found as CommentMarks;
			edits.push({ from: m.openFrom, to: m.openTo, text: "" });
			edits.push({ from: m.closeFrom, to: m.closeTo, text: "" });
			lastTo = m.closeTo;
		} else {
			edits.push({ from: s.start(), to: s.start(), text: marks.open });
			edits.push({ from: s.end(), to: s.end(), text: marks.close });
			lastTo = s.end();
		}
	}
	if (edits.length == 0) { return; }
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < ranges.length; i++) {
		const s = ranges[i];
		const k = wrapAt[i];
		if (k < 0) {
			const anchor = mapThrough(s.anchor, applied, Bias.Left);
			next.push(span(anchor, mapThrough(s.head, applied, Bias.Left)));
			continue;
		}
		const from = applied[k].from;
		const to = applied[k + 1].from + applied[k + 1].inserted;
		next.push(s.anchor <= s.head ? span(from, to) : span(to, from));
	}
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

export function addCommentCommands(table: CommandTable): void {
	table.set("toggleComments", toggleComments);
	table.set("toggleBlockComments", toggleBlockComments);
}

when (testBuild) {
	import { span } from "../model/core/selection";
	import { editorAt } from "../model/testing";
	import { heads, runner } from "./testing";

	test "a line comment goes after the indent and comes back off" {
		const run = runner([addCommentCommands]);
		const e = editorAt("fn {\n\tb();\n}", [7]);
		e.lineComment = "// ";
		run(e, "toggleComments");
		assert e.doc.text() == "fn {\n\t// b();\n}";
		assert heads(e) == "10";
		run(e, "toggleComments");
		assert e.doc.text() == "fn {\n\tb();\n}";
		assert heads(e) == "7";
	}

	test "a commented block takes one column, blank lines included" {
		const run = runner([addCommentCommands]);
		const e = editorAt("{\n\t\ta();\n\n\tc();\n}", [0]);
		e.lineComment = "// ";
		e.select({ ranges: [span(4, 15)], primary: 0 });
		run(e, "toggleComments");
		assert e.doc.text() == "{\n// \t\ta();\n// \n// \tc();\n}";
		assert heads(e) == "7-24";
		run(e, "toggleComments");
		assert e.doc.text() == "{\n\t\ta();\n\n\tc();\n}";
	}

	test "uncommenting takes the marker and at most its one space" {
		const run = runner([addCommentCommands]);
		const e = editorAt("//b();\n// c();\n//  d();\nx", [0]);
		e.lineComment = "// ";
		e.select({ ranges: [span(0, 24)], primary: 0 });
		run(e, "toggleComments");
		assert e.doc.text() == "b();\nc();\n d();\nx";
	}

	test "a selection ending at a line start leaves that line alone, and no marker means no change" {
		const run = runner([addCommentCommands]);
		const e = editorAt("a\nb\n", [0]);
		e.lineComment = "# ";
		e.select({ ranges: [span(0, 2)], primary: 0 });
		run(e, "toggleComments");
		assert e.doc.text() == "# a\nb\n";
		e.lineComment = null;
		run(e, "toggleComments");
		assert e.doc.text() == "# a\nb\n";
	}

	test "a block comment wraps a selection, selected with its markers, and comes back off" {
		const run = runner([addCommentCommands]);
		const e = editorAt("let x = 1 + 2;", [0]);
		e.blockComment = { open: "/* ", close: " */" };
		e.select({ ranges: [span(8, 9)], primary: 0 });
		run(e, "toggleBlockComments");
		assert e.doc.text() == "let x = /* 1 */ + 2;";
		assert heads(e) == "8-15";
		run(e, "toggleBlockComments");
		assert e.doc.text() == "let x = 1 + 2;";
		assert heads(e) == "8-9";
		e.blockComment = null;
		run(e, "toggleBlockComments");
		assert e.doc.text() == "let x = 1 + 2;";
	}

	test "a caret inside a block comment takes it off, a caret outside one wraps an empty comment" {
		const run = runner([addCommentCommands]);
		const e = editorAt("let x = /* 1 */ + 2;", [12]);
		e.blockComment = { open: "/* ", close: " */" };
		run(e, "toggleBlockComments");
		assert e.doc.text() == "let x = 1 + 2;";
		assert heads(e) == "9";
		const empty = editorAt("ab", [1]);
		empty.blockComment = { open: "/* ", close: " */" };
		run(empty, "toggleBlockComments");
		assert empty.doc.text() == "a/*  */b";
		assert heads(empty) == "1-7";
		run(empty, "toggleBlockComments");
		assert empty.doc.text() == "ab";
		assert heads(empty) == "1";
	}

	test "block comments span lines, wrap each selection, and one comment comes off once" {
		const run = runner([addCommentCommands]);
		const e = editorAt("f {\n\tx;\n}", [0]);
		e.blockComment = { open: "/* ", close: " */" };
		e.select({ ranges: [span(0, 4)], primary: 0 });
		run(e, "toggleBlockComments");
		assert e.doc.text() == "/* f {\n */\tx;\n}";
		assert heads(e) == "0-10";
		run(e, "toggleBlockComments");
		assert e.doc.text() == "f {\n\tx;\n}";
		assert heads(e) == "0-4";
		const two = editorAt("a b", [0]);
		two.blockComment = { open: "/* ", close: " */" };
		two.select({ ranges: [span(0, 1), span(2, 3)], primary: 0 });
		run(two, "toggleBlockComments");
		assert two.doc.text() == "/* a */ /* b */";
		assert heads(two) == "0-7,8-15";
		const inside = editorAt("/* ab */", [4, 5]);
		inside.blockComment = { open: "/* ", close: " */" };
		run(inside, "toggleBlockComments");
		assert inside.doc.text() == "ab";
		assert heads(inside) == "1,2";
	}

	test "a selection holding a block comment with only blanks around it takes the comment off" {
		const run = runner([addCommentCommands]);
		const e = editorAt(" /* a */ ", [0]);
		e.blockComment = { open: "/* ", close: " */" };
		e.select({ ranges: [span(0, 9)], primary: 0 });
		run(e, "toggleBlockComments");
		assert e.doc.text() == " a ";
	}
}
