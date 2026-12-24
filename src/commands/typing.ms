import { Document, Edit } from "../model/core/document";
import { Editor } from "../model/core/editor";
import { indentEnd, nextCluster, prevCluster, subwordLeft, subwordRight, wordLeft, wordRight } from "../model/core/motion";
import { BlockComment, DocComment } from "../model/core/language";
import { Sel, cursorAt, end, isEmpty, span, start } from "../model/core/selection";
import { pairAround, typeText } from "../model/editing/pairs";
import { VisualRow } from "../view/wrap";
import { Command, CommandTable, Context } from "./context";
import { rowAt } from "./motions";
import { Target, deleteEach, rewriteLines, touchedLines } from "./shared";

const OUTDENT_SPACES: int32 = 4;
const DOC_ALIGN = " ";
const OPENERS = "([{";
const CLOSERS = ")]}";

export function insertText(e: Editor, text: string): void {
	if (!text.includes("\n")) {
		typeText(e, text);
		return;
	}
	e.begin();
	e.replaceSelections(text);
	e.end();
}

function isBlank(b: int32): boolean { return b == " ".code || b == "\t".code; }

function blankLeft(doc: Document, limit: int32, at: int32): int32 {
	let k = at;
	while (k > limit && isBlank(doc.byteAt(k - 1))) { k -= 1; }
	return k;
}

function blankRight(doc: Document, at: int32): int32 {
	let k = at;
	while (k < doc.length() && isBlank(doc.byteAt(k))) { k += 1; }
	return k;
}

function commentContinued(e: Editor, line: int32, at: int32): string {
	if (e.lineComment === null) { return ""; }
	const marker = e.lineComment as string;
	const bare = marker.trimEnd();
	const doc = e.doc;
	const from = indentEnd(doc, line);
	if (at < from + bare.byteLength || doc.slice(from, from + bare.byteLength) != bare) { return ""; }
	if (e.blockComment !== null) {
		const open = (e.blockComment as BlockComment).open.trimEnd();
		const opens = doc.slice(from, Math.min(doc.lineEnd(line), from + open.byteLength)) == open;
		if (open.startsWith(bare) && opens) { return ""; }
	}
	return marker;
}

struct DocBreak {
	lead: string;
	extra: string | null;
}

function afterIndent(doc: Document, line: int32): [int32, string] {
	const from = blankRight(doc, doc.lineStart(line));
	return [from, doc.slice(from, doc.lineEnd(line))];
}

function commentOpenedAbove(e: Editor, c: DocComment, line: int32): int32 {
	if (e.blockComment === null) { return -1; }
	const open = (e.blockComment as BlockComment).open.trimEnd();
	const star = c.prefix.trimEnd();
	for (let l = line - 1; l >= 0; l--) {
		const [_from, text] = afterIndent(e.doc, l);
		if (text.startsWith(star)) {
			if (text.includes(c.close)) { return -1; }
			continue;
		}
		if (text.byteLength == 0) { continue; }
		const opened = text.byteLength < open.byteLength ? -1 : text.byteLastIndexOf(open, text.byteLength - open.byteLength);
		return opened >= 0 && text.byteIndexOf(c.close, opened + open.byteLength) < 0 ? l : -1;
	}
	return -1;
}

function docContinued(e: Editor, line: int32, at: int32): DocBreak | null {
	if (e.docComment === null) { return null; }
	const c = e.docComment as DocComment;
	const [from, text] = afterIndent(e.doc, line);
	const star = c.prefix.trimEnd();
	const afterOpen = text.startsWith(c.open) && at >= from + c.open.byteLength;
	const afterStar = text.startsWith(star) && at >= from + star.byteLength;
	if (!afterOpen && !(afterStar && commentOpenedAbove(e, c, line) >= 0)) { return null; }
	const close = text.byteIndexOf(c.close, 0);
	const closeAt = close < 0 ? -1 : from + close;
	if (closeAt >= 0 && at > closeAt) { return null; }
	return {
		lead: (afterOpen ? DOC_ALIGN : "") + c.prefix,
		extra: afterOpen && closeAt >= 0 ? (at == closeAt ? DOC_ALIGN : "") : null,
	};
}

function closingIndent(e: Editor, line: int32, at: int32): string | null {
	if (e.docComment === null) { return null; }
	const c = e.docComment as DocComment;
	const [from, text] = afterIndent(e.doc, line);
	if (!text.startsWith(c.close) || text.trimEnd() != c.close || at < from + c.close.byteLength) { return null; }
	const opener = commentOpenedAbove(e, c, line);
	if (opener < 0) { return null; }
	const start = e.doc.lineStart(opener);
	return e.doc.slice(start, blankRight(e.doc, start));
}

function newline(e: Editor, cx: Context): void {
	const doc = e.doc;
	const ranges = e.selections.ranges;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	let lastTo = 0;
	for (let i = 0; i < ranges.length; i++) {
		const s = ranges[i];
		const line = doc.lineOf(s.start());
		const lineFrom = doc.lineStart(line);
		const closing = closingIndent(e, line, s.start());
		const indent = closing !== null ? closing as string : doc.slice(lineFrom, Math.min(indentEnd(doc, line), s.start()));
		let from = s.start();
		let to = s.end();
		let text = "\n" + indent;
		let caret = text.byteLength;
		const comment = s.isEmpty() ? commentContinued(e, line, from) : "";
		const docBreak = s.isEmpty() && comment == "" ? docContinued(e, line, from) : null;
		const before = Math.max(blankLeft(doc, lineFrom, from), lastTo);
		const opener = before > lineFrom ? OPENERS.indexOf(String.fromCharCode(doc.byteAt(before - 1))) : -1;
		if (comment != "") {
			text += comment;
			caret = text.byteLength;
		} else if (docBreak !== null) {
			const d = docBreak as DocBreak;
			text += d.lead;
			caret = text.byteLength;
			if (d.extra !== null) { text += "\n" + indent + (d.extra as string); }
		} else if (opener >= 0) {
			const inner = "\n" + indent + e.indent;
			const after = blankRight(doc, to);
			const nextFrom = i + 1 < ranges.length ? ranges[i + 1].start() : doc.length();
			from = before;
			text = inner;
			if (after < doc.length() && after <= nextFrom && doc.byteAt(after) == CLOSERS.byteAt(opener)) {
				to = after;
				text = inner + "\n" + indent;
			}
			caret = inner.byteLength;
		} else if (s.isEmpty() && from > lineFrom && from == indentEnd(doc, line) && lineFrom >= lastTo) {
			from = lineFrom;
		}
		edits.push({ from, to, text });
		carets.push(caret);
		lastTo = to;
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < applied.length; i++) { next.push(cursorAt(applied[i].from + carets[i])); }
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function indent(e: Editor): void {
	const edits: Edit[] = [];
	for (const line of touchedLines(e)) {
		const at = e.doc.lineStart(line);
		edits.push({ from: at, to: at, text: e.indent });
	}
	rewriteLines(e, edits);
}

function outdentTo(doc: Document, line: int32, width: int32): int32 {
	const from = doc.lineStart(line);
	const end = doc.lineEnd(line);
	if (from < end && doc.byteAt(from) == "\t".code) { return from + 1; }
	const limit = Math.min(end, from + width);
	let to = from;
	while (to < limit && doc.byteAt(to) == " ".code) { to += 1; }
	return to;
}

function indentStopBefore(e: Editor, at: int32): int32 {
	const doc = e.doc;
	const from = doc.lineStart(doc.lineOf(at));
	if (at == from || at > blankRight(doc, from) || doc.byteAt(from) == "\t".code) { return at; }
	const unit = e.indent == "\t" ? OUTDENT_SPACES : e.indent.byteLength;
	return from + (((at - from - 1) / unit) as int32) * unit;
}

function outdent(e: Editor, cx: Context): void {
	const edits: Edit[] = [];
	for (const line of touchedLines(e)) {
		const from = e.doc.lineStart(line);
		const to = outdentTo(e.doc, line, e.indent == "\t" ? OUTDENT_SPACES : e.indent.byteLength);
		if (to > from) { edits.push({ from, to, text: "" }); }
	}
	rewriteLines(e, edits);
}

function tab(e: Editor, cx: Context): void {
	for (const s of e.selections.ranges) {
		if (e.doc.lineOf(s.start()) != e.doc.lineOf(s.end())) {
			indent(e);
			return;
		}
	}
	if (e.indent == "\t") {
		insertText(e, "\t");
		return;
	}
	const size = e.indent.byteLength;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	for (const s of e.selections.ranges) {
		const text = " ".repeat(size - (s.start() - e.doc.lineStart(e.doc.lineOf(s.start()))) % size);
		edits.push({ from: s.start(), to: s.end(), text });
		carets.push(text.byteLength);
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < applied.length; i++) { next.push(cursorAt(applied[i].from + carets[i])); }
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function deleteToward(group: string, by: Target): Command {
	return (e: Editor, cx: Context): void => {
		deleteEach(e, group, (doc: Document, at: int32): Sel => {
			const to = by(doc, at);
			return span(at, cx.folds.clipped(doc, to, to > at));
		});
	};
}

function deleteInRow(edge: (r: VisualRow) => int32): Command {
	return (e: Editor, cx: Context): void => {
		deleteToward("", (doc: Document, at: int32): int32 => edge(rowAt(doc, cx, at)))(e, cx);
	};
}

export function addTypingCommands(table: CommandTable): void {
	table.set("newline", newline);
	table.set("tab", tab);
	table.set("outdent", outdent);
	table.set("indent", (e: Editor, cx: Context): void => { indent(e); });
	table.set("backspace", (e: Editor, cx: Context): void => {
		deleteEach(e, "delete", (doc: Document, at: int32): Sel => {
			const pair = pairAround(e, at);
			if (pair !== null) { return pair as Sel; }
			const to = Math.min(prevCluster(doc, at), indentStopBefore(e, at));
			return span(at, cx.folds.clipped(doc, to, false));
		});
	});
	table.set("delete", deleteToward("delete", nextCluster));
	table.set("deleteWordLeft", deleteToward("", wordLeft));
	table.set("deleteWordRight", deleteToward("", wordRight));
	table.set("deleteToRowStart", deleteInRow((r: VisualRow): int32 => r.from));
	table.set("deleteToRowEnd", deleteInRow((r: VisualRow): int32 => r.to));
	table.set("deleteSubwordLeft", deleteToward("", subwordLeft));
	table.set("deleteSubwordRight", deleteToward("", subwordRight));
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { addHistoryCommands } from "./history";
	import { addMotionCommands } from "./motions";
	import { heads, runner } from "./testing";

	function docEditor(text: string, at: int32, open: string): Editor {
		const e = editorAt(text, [at]);
		e.lineComment = "// ";
		e.blockComment = { open: "/* ", close: " */" };
		e.docComment = { open, prefix: "* ", close: "*/" };
		return e;
	}

	test "a newline keeps the indent before the cursor" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("\t  code", [5]);
		run(e, "newline");
		assert e.doc.text() == "\t  co\n\t  de";
		assert heads(e) == "9";
	}

	test "a newline between brackets opens an indented line above the closer, as one step" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("\tif (x) {}", [9]);
		run(e, "newline");
		assert e.doc.text() == "\tif (x) {\n\t\t\n\t}";
		assert heads(e) == "12";
		run(e, "undo");
		assert e.doc.text() == "\tif (x) {}";
		const spaced = editorAt("f( a )", [3]);
		run(spaced, "newline");
		assert spaced.doc.text() == "f(\n\ta )";
		const tight = editorAt("[ ]", [1]);
		run(tight, "newline");
		assert tight.doc.text() == "[\n\t\n]";
		assert heads(tight) == "3";
		const unclosed = editorAt("call(", [5]);
		run(unclosed, "newline");
		assert unclosed.doc.text() == "call(\n\t";
		const mismatched = editorAt("(]", [1]);
		run(mismatched, "newline");
		assert mismatched.doc.text() == "(\n\t]";
	}

	test "a newline in a line comment continues it, only after the marker" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("\t// note", [8]);
		e.lineComment = "// ";
		run(e, "newline");
		assert e.doc.text() == "\t// note\n\t// ";
		assert heads(e) == "13";
		const before = editorAt("// x", [0]);
		before.lineComment = "// ";
		run(before, "newline");
		assert before.doc.text() == "\n// x";
		const plain = editorAt("// x", [4]);
		run(plain, "newline");
		assert plain.doc.text() == "// x\n";
	}

	test "a newline over a selection or on a block comment opener that starts like the marker does not continue it" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("// note", [0]);
		e.lineComment = "// ";
		e.select({ ranges: [span(3, 5)], primary: 0 });
		run(e, "newline");
		assert e.doc.text() == "// \nte";
		const lua = editorAt("--[[ x", [6]);
		lua.lineComment = "-- ";
		lua.blockComment = { open: "--[[ ", close: " ]]" };
		run(lua, "newline");
		assert lua.doc.text() == "--[[ x\n";
	}

	test "a newline inside a doc comment continues the star, after its opener too, aligned under the opener's star" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const middle = docEditor("\t/**\n\t * a\n\t */", 10, "/**");
		run(middle, "newline");
		assert middle.doc.text() == "\t/**\n\t * a\n\t * \n\t */" && heads(middle) == "15";
		const opening = docEditor("\t/**", 4, "/**");
		run(opening, "newline");
		assert opening.doc.text() == "\t/**\n\t * " && heads(opening) == "9";
		const c = docEditor("/* x", 4, "/*");
		run(c, "newline");
		assert c.doc.text() == "/* x\n * ";
		const single = docEditor("/* x", 4, "/**");
		run(single, "newline");
		assert single.doc.text() == "/* x\n";
	}

	test "a newline between a doc opener and its closer puts the closer on its own line under the star" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const shut = docEditor("/***/", 3, "/**");
		run(shut, "newline");
		assert shut.doc.text() == "/**\n * \n */" && heads(shut) == "7";
		const spaced = docEditor("/** a */", 5, "/**");
		run(spaced, "newline");
		assert spaced.doc.text() == "/** a\n * \n */" && heads(spaced) == "9";
	}

	test "a newline before the star, outside a comment, or after the closer does not continue the star" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const before = docEditor("/**\n * a\n */", 5, "/**");
		run(before, "newline");
		assert before.doc.text() == "/**\n\n * a\n */";
		const outside = docEditor("x\n * y", 6, "/**");
		run(outside, "newline");
		assert outside.doc.text() == "x\n * y\n ";
		const closed = docEditor("/* a */\n * y", 12, "/**");
		run(closed, "newline");
		assert closed.doc.text() == "/* a */\n * y\n ";
		const after = docEditor("\t/**\n\t * a\n\t */", 15, "/**");
		run(after, "newline");
		assert after.doc.text() == "\t/**\n\t * a\n\t */\n\t" && heads(after) == "17";
	}

	test "a newline at the end of the indent moves the indent down with the line" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("\t\tx", [2]);
		run(e, "newline");
		assert e.doc.text() == "\n\t\tx";
		assert heads(e) == "3";
		const two = editorAt("\ta\n\tb", [1, 4]);
		run(two, "newline");
		assert two.doc.text() == "\n\ta\n\n\tb";
		assert heads(two) == "2,6";
	}

	test "backspace in the indent of a space-indented line deletes back to the previous indent stop" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("        x", [8]);
		e.indent = "    ";
		run(e, "backspace");
		assert e.doc.text() == "    x" && heads(e) == "4";
		const odd = editorAt("      x", [6]);
		odd.indent = "    ";
		run(odd, "backspace");
		assert odd.doc.text() == "    x" && heads(odd) == "4";
		const tabbed = editorAt("      x", [6]);
		run(tabbed, "backspace");
		assert tabbed.doc.text() == "    x";
		const inside = editorAt("        x", [6]);
		inside.indent = "    ";
		run(inside, "backspace");
		assert inside.doc.text() == "      x" && heads(inside) == "4";
	}

	test "backspace on a tab-indented line, past the indent or at a line start deletes one cluster" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const tabs = editorAt("\t\tx", [2]);
		tabs.indent = "    ";
		run(tabs, "backspace");
		assert tabs.doc.text() == "\tx";
		const mixed = editorAt("\t  x", [3]);
		mixed.indent = "    ";
		run(mixed, "backspace");
		assert mixed.doc.text() == "\t x";
		const spaceFirst = editorAt("  \tx", [3]);
		spaceFirst.indent = "    ";
		run(spaceFirst, "backspace");
		assert spaceFirst.doc.text() == "x";
		const past = editorAt("    a   b", [8]);
		past.indent = "    ";
		run(past, "backspace");
		assert past.doc.text() == "    a  b";
		const start = editorAt("a\n    b", [2]);
		start.indent = "    ";
		run(start, "backspace");
		assert start.doc.text() == "a    b";
	}

	test "backspace to indent stops at several cursors is one step" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("    a\n      b", [4, 12]);
		e.indent = "  ";
		run(e, "backspace");
		assert e.doc.text() == "  a\n    b" && heads(e) == "2,8";
		run(e, "undo");
		assert e.doc.text() == "    a\n      b";
	}

	test "backspace at several cursors deletes one cluster each and is one step" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("a😀\nb😀", [5, 11]);
		run(e, "backspace");
		assert e.doc.text() == "a\nb";
		assert heads(e) == "1,3";
		run(e, "undo");
		assert e.doc.text() == "a😀\nb😀";
	}

	test "backspace between an inserted pair deletes both" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("f", [1]);
		insertText(e, "(");
		assert e.doc.text() == "f()";
		run(e, "backspace");
		assert e.doc.text() == "f" && heads(e) == "1";
		const kept = editorAt("()", [1]);
		run(kept, "backspace");
		assert kept.doc.text() == ")";
	}

	test "deleting words at cursors in one word merges into one cursor" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("hello world", [2, 4]);
		run(e, "deleteWordLeft");
		assert e.doc.text() == "o world";
		assert heads(e) == "0";
	}

	test "delete and delete word right remove forward from each cursor, one undo step each" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("ab cd\nef", [0, 6]);
		run(e, "delete");
		assert e.doc.text() == "b cd\nf";
		assert heads(e) == "0,5";
		run(e, "deleteWordRight");
		assert e.doc.text() == " cd\n";
		assert heads(e) == "0,4";
		run(e, "undo");
		assert e.doc.text() == "b cd\nf";
		run(e, "undo");
		assert e.doc.text() == "ab cd\nef";
	}

	test "subword deletes are one step each" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const del = editorAt("fooBar baz", [6]);
		run(del, "deleteSubwordLeft");
		assert del.doc.text() == "foo baz";
		assert heads(del) == "3";
		run(del, "deleteSubwordRight");
		assert del.doc.text() == "foo";
		run(del, "undo");
		assert del.doc.text() == "foo baz";
	}

	test "deleting to the row's start or end stops at the wrapped row's, from each cursor and in one step" {
		const run = runner([addTypingCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("  ab cd\nef gh", [4, 10]);
		run(e, "deleteToRowEnd");
		assert e.doc.text() == "  ab\nef" && heads(e) == "4,7";
		run(e, "deleteToRowStart");
		assert e.doc.text() == "\n" && heads(e) == "0,1";
		run(e, "undo");
		assert e.doc.text() == "  ab\nef";
		run(e, "toggleWrap");
		const wrapped = editorAt("aaaa bbbb cccc", [7]);
		run(wrapped, "deleteToRowEnd");
		assert wrapped.doc.text() == "aaaa bbcccc" && heads(wrapped) == "7";
		run(wrapped, "undo");
		run(wrapped, "deleteToRowStart");
		assert wrapped.doc.text() == "aaaa bb cccc" && heads(wrapped) == "5";
	}

	test "tab over lines indents each line once and outdent takes it back" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("a\nb\nc", [0]);
		e.select({ ranges: [span(0, 3)], primary: 0 });
		run(e, "tab");
		assert e.doc.text() == "\ta\n\tb\nc";
		assert heads(e) == "0-5";
		run(e, "outdent");
		assert e.doc.text() == "a\nb\nc";
	}

	test "outdent takes a tab or up to four spaces from each selected line" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("      x\n\ty\nz", [0]);
		e.select({ ranges: [span(0, 11)], primary: 0 });
		run(e, "outdent");
		assert e.doc.text() == "  x\ny\nz";
		assert heads(e) == "0-6";
		run(e, "outdent");
		assert e.doc.text() == "x\ny\nz";
		assert heads(e) == "0-4";
	}

	test "with a space indent, tab fills to the next stop, enter and indent add the unit, outdent takes it" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("ab", [1]);
		e.indent = "  ";
		run(e, "tab");
		assert e.doc.text() == "a b" && heads(e) == "2";
		run(e, "tab");
		assert e.doc.text() == "a   b" && heads(e) == "4";
		const block = editorAt("if (x) {}", [8]);
		block.indent = "    ";
		run(block, "newline");
		assert block.doc.text() == "if (x) {\n    \n}" && heads(block) == "13";
		const lines = editorAt("a\n   b", [0]);
		lines.indent = "  ";
		lines.select({ ranges: [span(0, 6)], primary: 0 });
		run(lines, "indent");
		assert lines.doc.text() == "  a\n     b";
		run(lines, "outdent");
		run(lines, "outdent");
		assert lines.doc.text() == "a\n b";
	}

	test "indent shifts the line under each cursor once and outdent takes it back" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("a\nb\nc", [1, 3]);
		run(e, "indent");
		assert e.doc.text() == "\ta\n\tb\nc";
		assert heads(e) == "2,5";
		run(e, "outdent");
		assert e.doc.text() == "a\nb\nc";
		assert heads(e) == "1,3";
	}

	test "typed letters undo as one word" {
		const run = runner([addTypingCommands, addHistoryCommands]);
		const e = editorAt("", [0]);
		insertText(e, "a");
		insertText(e, "b");
		run(e, "newline");
		insertText(e, "c");
		run(e, "undo");
		assert e.doc.text() == "ab\n";
		run(e, "undo");
		assert e.doc.text() == "ab";
		run(e, "undo");
		assert e.doc.text() == "";
	}
}
