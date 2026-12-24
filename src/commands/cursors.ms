import { Editor } from "../model/core/editor";
import { columnOf, offsetAtColumn } from "../model/core/motion";
import { Sel, Selections, cursorAt, end, isEmpty, primaryRange, sameSelections, single, span, start } from "../model/core/selection";
import { Query, nextMatch, prevMatch, selectAllMatches } from "../model/navigation/find";
import { BracketPair, enclosingBrackets } from "../model/editing/brackets";
import { Command, CommandTable, Context } from "./context";
import { addPrimary, afterLine, linesOf, replacePrimary, reselect, wordSpan } from "./shared";

function addCursor(e: Editor, rows: int32): void {
	const ranges = e.selections.ranges;
	const from = rows < 0 ? ranges[0] : ranges[ranges.length - 1];
	const line = e.doc.lineOf(from.head) + rows;
	if (line < 0 || line >= e.doc.lineCount()) { return; }
	const goal = from.goal !== null ? from.goal as int32 : columnOf(e.doc, from.head);
	const head = offsetAtColumn(e.doc, line, goal);
	addPrimary(e, { anchor: head, head, goal });
}

function selectOccurrence(e: Editor, backwards: boolean, replace: boolean): void {
	const ranges = e.selections.ranges;
	const primary = e.selections.primaryRange();
	if (primary.isEmpty()) {
		const word = wordSpan(e.doc, primary.head);
		if (!word.isEmpty()) {
			replacePrimary(e, word);
			e.wordwiseNext = e.selections;
		}
		return;
	}
	const wordwise = e.wordwiseNext !== null
		&& e.selections.sameSelections(e.wordwiseNext as Selections);
	const q: Query = {
		text: e.doc.slice(primary.start(), primary.end()),
		caseSensitive: e.caseSensitive,
		wholeWord: wordwise,
	};
	const at = backwards ? prevMatch(e.doc, q, ranges[0].start()) :
		nextMatch(e.doc, q, ranges[ranges.length - 1].end());
	if (ranges.some((s: Sel): boolean => s.start() == at)) { return; }
	const found = span(at, at + q.text.byteLength);
	if (replace) { replacePrimary(e, found); }
	else { addPrimary(e, found); }
	if (wordwise) { e.wordwiseNext = e.selections; }
}

function selectAllOccurrences(e: Editor, cx: Context): void {
	const primary = e.selections.primaryRange();
	const s = primary.isEmpty() ? wordSpan(e.doc, primary.head) : primary;
	if (s.isEmpty()) { return; }
	const q: Query = {
		text: e.doc.slice(s.start(), s.end()),
		caseSensitive: e.caseSensitive,
		wholeWord: primary.isEmpty(),
	};
	const _n = e.selectAllMatches(q);
}

function selectLine(e: Editor, cx: Context): void {
	reselect(e, (s: Sel): Sel => {
		const [first, last] = linesOf(e.doc, s);
		return span(e.doc.lineStart(first), afterLine(e.doc, last));
	});
}

function toEnclosingBracket(e: Editor, cx: Context): void {
	const doc = e.doc;
	reselect(e, (s: Sel): Sel => {
		const found = doc.enclosingBrackets(s.start(), s.end());
		if (found === null) { return s; }
		const p = found as BracketPair;
		const inside = s.start() > p.open && s.end() <= p.close;
		const onCloser = s.start() >= p.close && s.end() <= p.close + 1;
		if (onCloser) { return cursorAt(inside ? p.open + 1 : p.open); }
		return cursorAt(inside ? p.close : p.close + 1);
	});
}

function cancel(e: Editor, cx: Context): void {
	if (e.selections.ranges.length > 1) {
		e.select({ ranges: [e.oldestRange()], primary: 0 });
		return;
	}
	const s = e.selections.primaryRange();
	if (!s.isEmpty()) { e.select(single(s.head)); }
}

export function addCursorCommands(table: CommandTable): void {
	table.set("selectAll", (e: Editor, cx: Context): void => {
		e.select({ ranges: [span(0, e.doc.length())], primary: 0 });
	});
	table.set("selectLine", selectLine);
	const occurrence = (backwards: boolean, replace: boolean): Command =>
		(e: Editor, cx: Context): void => { selectOccurrence(e, backwards, replace); };
	table.set("selectNextOccurrence", occurrence(false, false));
	table.set("selectPreviousOccurrence", occurrence(true, false));
	table.set("skipToNextOccurrence", occurrence(false, true));
	table.set("selectAllOccurrences", selectAllOccurrences);
	table.set("moveToEnclosingBracket", toEnclosingBracket);
	table.set("addCursorAbove", (e: Editor, cx: Context): void => { addCursor(e, -1); });
	table.set("addCursorBelow", (e: Editor, cx: Context): void => { addCursor(e, 1); });
	table.set("collapse", cancel);
}

when (testBuild) {
	import { single } from "../model/core/selection";
	import { editorAt } from "../model/testing";
	import { addHistoryCommands } from "./history";
	import { addMotionCommands } from "./motions";
	import { insertText } from "./typing";
	import { heads, runner } from "./testing";

	test "the caret goes to the other end of the pair around it" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("f(a[b]c)", [2]);
		run(e, "moveToEnclosingBracket");
		assert heads(e) == "7";
		run(e, "moveToEnclosingBracket");
		assert heads(e) == "2";
		e.select(single(8));
		run(e, "moveToEnclosingBracket");
		assert heads(e) == "1";
		run(e, "moveToEnclosingBracket");
		assert heads(e) == "8";
		e.select(single(0));
		run(e, "moveToEnclosingBracket");
		assert heads(e) == "0";
	}

	test "next occurrence selects the word, then the next match, wrapping" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo bar foo foo", [9]);
		run(e, "selectNextOccurrence");
		assert heads(e) == "8-11";
		run(e, "selectNextOccurrence");
		assert heads(e) == "8-11,12-15";
		run(e, "selectNextOccurrence");
		assert heads(e) == "0-3,8-11,12-15";
		assert e.selections.primary == 0;
	}

	test "next occurrence from a caret takes whole words, ASCII case aside" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo food Foo foo", [1]);
		run(e, "selectNextOccurrence");
		run(e, "selectNextOccurrence");
		assert heads(e) == "0-3,9-12";
		run(e, "selectNextOccurrence");
		assert heads(e) == "0-3,9-12,13-16";
	}

	test "next occurrence from a selection takes any match" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo food", [0]);
		e.select({ ranges: [span(0, 3)], primary: 0 });
		run(e, "selectNextOccurrence");
		assert heads(e) == "0-3,4-7";
	}

	test "next occurrence on an empty line leaves the cursor alone" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("a\n\nb", [2]);
		run(e, "selectNextOccurrence");
		assert heads(e) == "2";
	}

	test "previous occurrence adds matches backwards and stops once they are all selected" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo bar foo foo", [13]);
		run(e, "selectPreviousOccurrence");
		assert heads(e) == "12-15";
		run(e, "selectPreviousOccurrence");
		assert heads(e) == "8-11,12-15";
		run(e, "selectPreviousOccurrence");
		assert heads(e) == "0-3,8-11,12-15";
		assert e.selections.primary == 0;
		run(e, "selectPreviousOccurrence");
		assert heads(e) == "0-3,8-11,12-15";
	}

	test "skipping moves the newest selection on to the next occurrence, wrapping, words from a caret" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo food foo", [1]);
		run(e, "skipToNextOccurrence");
		assert heads(e) == "0-3";
		run(e, "skipToNextOccurrence");
		assert heads(e) == "9-12";
		run(e, "skipToNextOccurrence");
		assert heads(e) == "0-3";
		const two = editorAt("foo bar foo foo", [0]);
		two.select({ ranges: [span(0, 3)], primary: 0 });
		run(two, "selectNextOccurrence");
		assert heads(two) == "0-3,8-11";
		run(two, "skipToNextOccurrence");
		assert heads(two) == "0-3,12-15";
		assert two.selections.primary == 1;
	}

	test "all occurrences from a caret select every whole word" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("ab abc ab", [7]);
		run(e, "selectAllOccurrences");
		assert heads(e) == "0-2,7-9";
		assert e.selections.primary == 1;
	}

	test "a cursor added below lands at the same column" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("abc\nabc\nab", [2]);
		run(e, "addCursorBelow");
		run(e, "addCursorBelow");
		assert heads(e) == "2,6,10";
		insertText(e, "!");
		assert e.doc.text() == "ab!c\nab!c\nab!";
	}

	test "a cursor added above becomes primary and stops at the first line" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("abc\nabc", [6]);
		run(e, "addCursorAbove");
		assert heads(e) == "2,6";
		assert e.selections.primary == 0;
		run(e, "addCursorAbove");
		assert heads(e) == "2,6";
	}

	test "select line takes whole lines, and select all then collapse ends at the document end" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("one\ntwo\nthree", [5]);
		run(e, "selectLine");
		assert heads(e) == "4-8";
		e.select({ ranges: [span(1, 5)], primary: 0 });
		run(e, "selectLine");
		assert heads(e) == "0-8";
		run(e, "selectAll");
		assert heads(e) == "0-13";
		run(e, "collapse");
		assert heads(e) == "13";
	}

	test "escape keeps the oldest of several selections with its range, then collapses it" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("foo foo foo", [1]);
		run(e, "selectNextOccurrence");
		run(e, "selectNextOccurrence");
		run(e, "selectNextOccurrence");
		assert heads(e) == "0-3,4-7,8-11";
		run(e, "collapse");
		assert heads(e) == "0-3";
		run(e, "collapse");
		assert heads(e) == "3";
		run(e, "collapse");
		assert heads(e) == "3";
		const above = editorAt("abc\nabc", [6]);
		run(above, "addCursorAbove");
		assert heads(above) == "2,6";
		run(above, "collapse");
		assert heads(above) == "6";
	}

	test "selection undo goes back through motions and leaves the text as it is" {
		const run = runner([addCursorCommands, addMotionCommands, addHistoryCommands]);
		const e = editorAt("one two", [0]);
		run(e, "wordRight");
		run(e, "selectWordRight");
		assert heads(e) == "3-7";
		insertText(e, "X");
		assert e.doc.text() == "oneX";
		run(e, "undoSelection");
		assert heads(e) == "3-4";
		run(e, "undoSelection");
		assert heads(e) == "3";
		run(e, "undoSelection");
		assert heads(e) == "0";
		run(e, "redoSelection");
		assert heads(e) == "3";
		assert e.doc.text() == "oneX";
	}
}
