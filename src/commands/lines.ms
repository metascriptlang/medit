import { Bias, Document, Edit } from "../model/core/document";
import { Editor, mapThrough } from "../model/core/editor";
import { columnOf, indentEnd, offsetAtColumn } from "../model/core/motion";
import { Sel, cursorAt, end, isEmpty } from "../model/core/selection";
import { CommandTable, Context } from "./context";
import { commentRange } from "./comments";
import { LineGroup, commit, lineGroups, linesOf, shiftEach } from "./shared";

function moveLines(e: Editor, down: boolean): void {
	const doc = e.doc;
	const groups = lineGroups(e, true);
	const edits: Edit[] = [];
	const shifts: int32[] = [];
	for (const g of groups) {
		const block = doc.slice(doc.lineStart(g.first), doc.lineEnd(g.last));
		if (down && g.last + 1 < doc.lineCount()) {
			const below = doc.line(g.last + 1);
			edits.push({
				from: doc.lineStart(g.first),
				to: doc.lineEnd(g.last + 1),
				text: below + "\n" + block,
			});
			shifts.push(below.byteLength + 1);
		} else if (!down && g.first > 0) {
			const above = doc.line(g.first - 1);
			edits.push({
				from: doc.lineStart(g.first - 1),
				to: doc.lineEnd(g.last),
				text: block + "\n" + above,
			});
			shifts.push(-(above.byteLength + 1));
		} else {
			shifts.push(0);
		}
	}
	commit(e, edits, shiftEach(e, groups, shifts));
}

function duplicateLines(e: Editor, up: boolean): void {
	const doc = e.doc;
	const groups = lineGroups(e, false);
	const edits: Edit[] = [];
	const shifts: int32[] = [];
	let delta = 0;
	for (const g of groups) {
		const block = doc.slice(doc.lineStart(g.first), doc.lineEnd(g.last));
		const grown = block.byteLength + 1;
		if (up) {
			const at = doc.lineEnd(g.last);
			edits.push({ from: at, to: at, text: "\n" + block });
			shifts.push(delta);
		} else {
			const at = doc.lineStart(g.first);
			edits.push({ from: at, to: at, text: block + "\n" });
			shifts.push(delta + grown);
		}
		delta += grown;
	}
	commit(e, edits, shiftEach(e, groups, shifts));
}

function deleteLines(e: Editor, cx: Context): void {
	const doc = e.doc;
	const groups = lineGroups(e, true);
	const edits: Edit[] = [];
	const columns: int32[] = [];
	let primary = 0;
	let i = 0;
	for (const g of groups) {
		columns.push(columnOf(doc, e.selections.ranges[i].head));
		if (e.selections.primary >= i) { primary = columns.length - 1; }
		i += g.members;
		if (g.last + 1 < doc.lineCount()) {
			edits.push({ from: doc.lineStart(g.first), to: doc.lineStart(g.last + 1), text: "" });
		} else {
			edits.push({ from: Math.max(0, doc.lineStart(g.first) - 1), to: doc.length(), text: "" });
		}
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let k = 0; k < applied.length; k++) {
		next.push(cursorAt(offsetAtColumn(doc, doc.lineOf(applied[k].from), columns[k])));
	}
	e.select({ ranges: next, primary });
	e.end();
}

function openLine(e: Editor, below: boolean): void {
	const doc = e.doc;
	const edits: Edit[] = [];
	const indents: int32[] = [];
	for (const s of e.selections.ranges) {
		const line = doc.lineOf(s.head);
		const indent = doc.slice(doc.lineStart(line), indentEnd(doc, line));
		indents.push(indent.byteLength);
		const at = below ? doc.lineEnd(line) : doc.lineStart(line);
		edits.push({ from: at, to: at, text: below ? "\n" + indent : indent + "\n" });
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let k = 0; k < applied.length; k++) {
		const c = applied[k];
		next.push(cursorAt(below ? c.from + c.inserted : c.from + indents[k]));
	}
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function joinedRows(e: Editor): LineGroup[] {
	const groups: LineGroup[] = [];
	for (const s of e.selections.ranges) {
		const [first, last] = linesOf(e.doc, s);
		const until = Math.max(first, last - 1);
		const k = groups.length - 1;
		if (k >= 0 && first <= groups[k].last + 1) {
			groups[k] = {
				first: groups[k].first,
				last: Math.max(until, groups[k].last),
				members: groups[k].members + 1,
			};
		} else {
			groups.push({ first, last: until, members: 1 });
		}
	}
	return groups;
}

function joinEdit(doc: Document, line: int32, marker: string | null): Edit {
	const below = line + 1;
	let to = indentEnd(doc, below);
	if (marker !== null && !commentRange(doc, line, marker as string).isEmpty()) {
		to = commentRange(doc, below, marker as string).end();
	}
	return { from: doc.lineEnd(line), to, text: to < doc.lineEnd(below) ? " " : "" };
}

function joinLines(e: Editor, cx: Context): void {
	const doc = e.doc;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	let primary = 0;
	let i = 0;
	for (const g of joinedRows(e)) {
		carets.push(doc.lineEnd(g.last));
		if (e.selections.primary >= i) { primary = carets.length - 1; }
		i += g.members;
		for (let line = g.first; line <= g.last && line + 1 < doc.lineCount(); line++) {
			edits.push(joinEdit(doc, line, e.lineComment));
		}
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (const at of carets) { next.push(cursorAt(mapThrough(at, applied, Bias.Left))); }
	e.select({ ranges: next, primary });
	e.end();
}

export function addLineCommands(table: CommandTable): void {
	table.set("newlineBelow", (e: Editor, cx: Context): void => { openLine(e, true); });
	table.set("newlineAbove", (e: Editor, cx: Context): void => { openLine(e, false); });
	table.set("moveLineUp", (e: Editor, cx: Context): void => { moveLines(e, false); });
	table.set("moveLineDown", (e: Editor, cx: Context): void => { moveLines(e, true); });
	table.set("duplicateLineUp", (e: Editor, cx: Context): void => { duplicateLines(e, true); });
	table.set("duplicateLineDown", (e: Editor, cx: Context): void => { duplicateLines(e, false); });
	table.set("deleteLine", deleteLines);
	table.set("joinLines", joinLines);
}

when (testBuild) {
	import { single, span } from "../model/core/selection";
	import { editorAt } from "../model/testing";
	import { addHistoryCommands } from "./history";
	import { heads, runner } from "./testing";

	test "lines move up and down with their selections, and stop at the ends" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("a\nbb\nc", [3]);
		run(e, "moveLineUp");
		assert e.doc.text() == "bb\na\nc";
		assert heads(e) == "1";
		run(e, "moveLineUp");
		assert e.doc.text() == "bb\na\nc";
		run(e, "moveLineDown");
		run(e, "moveLineDown");
		assert e.doc.text() == "a\nc\nbb";
		assert heads(e) == "5";
		run(e, "undo");
		assert e.doc.text() == "a\nbb\nc";
	}

	test "a block of selected lines moves as one" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("a\nb\nc\nd", [2, 4]);
		run(e, "moveLineDown");
		assert e.doc.text() == "a\nd\nb\nc";
		assert heads(e) == "4,6";
	}

	test "duplicating down moves the cursor onto the copy, duplicating up keeps it" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("ab\ncd", [1]);
		run(e, "duplicateLineDown");
		assert e.doc.text() == "ab\nab\ncd";
		assert heads(e) == "4";
		run(e, "duplicateLineUp");
		assert e.doc.text() == "ab\nab\nab\ncd";
		assert heads(e) == "4";
	}

	test "cursors on neighbouring lines duplicate their own lines" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("a\nb", [0, 2]);
		run(e, "duplicateLineDown");
		assert e.doc.text() == "a\na\nb\nb";
		assert heads(e) == "2,6";
	}

	test "deleting a line keeps the column on the line that takes its place" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("ab\ncd\nef", [1]);
		run(e, "deleteLine");
		assert e.doc.text() == "cd\nef";
		assert heads(e) == "1";
		e.select(single(4));
		run(e, "deleteLine");
		assert e.doc.text() == "cd";
		assert heads(e) == "1";
		run(e, "deleteLine");
		assert e.doc.text() == "";
		assert heads(e) == "0";
	}

	test "a new line below or above keeps the indent" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("\tab", [2]);
		run(e, "newlineBelow");
		assert e.doc.text() == "\tab\n\t";
		assert heads(e) == "5";
		e.select(single(1));
		run(e, "newlineAbove");
		assert e.doc.text() == "\t\n\tab\n\t";
		assert heads(e) == "1";
	}

	test "joining lines drops the next line's indent for one space and leaves the caret at the seam" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("let a =\n    1 +\n\t2;", [2]);
		run(e, "joinLines");
		assert e.doc.text() == "let a = 1 +\n\t2;";
		assert heads(e) == "7";
		run(e, "joinLines");
		assert e.doc.text() == "let a = 1 + 2;";
		assert heads(e) == "11";
		run(e, "undo");
		assert e.doc.text() == "let a = 1 +\n\t2;";
		const blank = editorAt("a\n  \nb", [0]);
		run(blank, "joinLines");
		assert blank.doc.text() == "a\nb";
		assert heads(blank) == "1";
		const last = editorAt("ab", [0]);
		run(last, "joinLines");
		assert last.doc.text() == "ab";
		assert heads(last) == "2";
	}

	test "joining a selection joins its lines, short of a line it only touches" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("a\nb\nc\nd", [0]);
		e.select({ ranges: [span(0, 5)], primary: 0 });
		run(e, "joinLines");
		assert e.doc.text() == "a b c\nd";
		assert heads(e) == "3";
		const touching = editorAt("a\nb\nc", [0]);
		touching.select({ ranges: [span(0, 4)], primary: 0 });
		run(touching, "joinLines");
		assert touching.doc.text() == "a b\nc";
	}

	test "cursors join their own lines in one step, and cursors on neighbouring lines join as one" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("a\nb\nc\nd", [0, 4]);
		run(e, "joinLines");
		assert e.doc.text() == "a b\nc d";
		assert heads(e) == "1,5";
		run(e, "undo");
		assert e.doc.text() == "a\nb\nc\nd";
		const near = editorAt("a\nb\nc", [0, 2]);
		run(near, "joinLines");
		assert near.doc.text() == "a b c";
		assert heads(near) == "3";
	}

	test "joining a comment line takes the next line's marker, other lines keep theirs" {
		const run = runner([addLineCommands, addHistoryCommands]);
		const e = editorAt("// one\n  // two\nx", [0]);
		e.lineComment = "// ";
		run(e, "joinLines");
		assert e.doc.text() == "// one two\nx";
		const code = editorAt("x();\n// note", [0]);
		code.lineComment = "// ";
		run(code, "joinLines");
		assert code.doc.text() == "x(); // note";
	}
}
