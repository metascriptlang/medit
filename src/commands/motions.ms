import { Document } from "../model/core/document";
import { Editor } from "../model/core/editor";
import { indentEnd, nextCluster, prevCluster, smartHome, subwordLeft, subwordRight, wordLeft, wordRight } from "../model/core/motion";
import { Sel, end, isEmpty, start } from "../model/core/selection";
import { lineAfter, shownEnd, shownLine } from "../model/navigation/foldQueries";
import { VisualRow, cellIn, offsetIn, rowIndexOf, rowsOf } from "../view/wrap";
import { Command, CommandTable, Context } from "./context";
import { Target, moved, reselect } from "./shared";

type Motion = (e: Editor, cx: Context, extend: boolean) => void;

function outsideFolds(cx: Context, target: (doc: Document, s: Sel) => int32): (doc: Document, s: Sel) => int32 {
	return (doc: Document, s: Sel): int32 => {
		const head = target(doc, s);
		return cx.folds.clipped(doc, head, head > s.head);
	};
}

function jump(to: Target): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => to(doc, s.head)));
	};
}

function step(by: Target, toStart: boolean): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
			if (!extend && !s.isEmpty()) { return toStart ? s.start() : s.end(); }
			return by(doc, s.head);
		}));
	};
}

function byRows(rows: int32): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => { vertical(e, cx, extend, rows); };
}

function byPages(pages: int32): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		vertical(e, cx, extend, pages * cx.pageRows());
	};
}

function docStart(doc: Document, at: int32): int32 { return 0; }

function docEnd(doc: Document, at: int32): int32 { return doc.length(); }

export function rowAt(doc: Document, cx: Context, at: int32): VisualRow {
	const rows = rowsOf(doc, doc.lineOf(at), cx.wrapWidth(), [], cx.folds.shown(doc));
	return rows[rowIndexOf(rows, at)];
}

function toRowStart(e: Editor, cx: Context, extend: boolean): void {
	moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
		const r = rowAt(doc, cx, s.head);
		const soft = r.from;
		const home = doc.lineOf(s.head) == r.line ? s.head : doc.lineEnd(r.line);
		return soft > indentEnd(doc, r.line) && s.head != soft ? soft : doc.smartHome(home);
	}));
}

function toRowEnd(e: Editor, cx: Context, extend: boolean): void {
	moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
		const r = rowAt(doc, cx, s.head);
		const soft = r.last ? r.to : prevCluster(doc, r.to);
		return s.head != soft ? soft : doc.shownEnd(cx.folds.shown(doc), r.line);
	}));
}

function vertical(e: Editor, cx: Context, extend: boolean, rows: int32): void {
	const doc = e.doc;
	const width = cx.wrapWidth();
	const last = doc.lineCount() - 1;
	const folds = cx.folds.shown(doc);
	reselect(e, (s: Sel): Sel => {
		let line = doc.shownLine(folds, doc.lineOf(s.head));
		let lineRows = rowsOf(doc, line, width, [], folds);
		let row = rowIndexOf(lineRows, s.head);
		const goal = s.goal !== null ? s.goal as int32 : cellIn(doc, lineRows[row], s.head, [], folds);
		row += rows;
		while (row < 0 && line > 0) {
			line = doc.shownLine(folds, line - 1);
			lineRows = rowsOf(doc, line, width, [], folds);
			row += lineRows.length as int32;
		}
		while (row >= (lineRows.length as int32)) {
			const below = doc.lineAfter(folds, line);
			if (below > last) { break; }
			row -= lineRows.length as int32;
			line = below;
			lineRows = rowsOf(doc, line, width, [], folds);
		}
		let head = 0;
		if (row >= (lineRows.length as int32)) { head = doc.length(); }
		else if (row >= 0) { head = offsetIn(doc, lineRows[row], goal, [], folds); }
		return { anchor: extend ? s.anchor : head, head, goal };
	});
}

export function addMotionCommands(table: CommandTable): void {
	const addMotion = (name: string, selectName: string, motion: Motion): void => {
		table.set(name, (e: Editor, cx: Context): void => { motion(e, cx, false); });
		table.set(selectName, (e: Editor, cx: Context): void => { motion(e, cx, true); });
	};
	addMotion("left", "selectLeft", step(prevCluster, true));
	addMotion("right", "selectRight", step(nextCluster, false));
	addMotion("up", "selectUp", byRows(-1));
	addMotion("down", "selectDown", byRows(1));
	addMotion("pageUp", "selectPageUp", byPages(-1));
	addMotion("pageDown", "selectPageDown", byPages(1));
	addMotion("wordLeft", "selectWordLeft", jump(wordLeft));
	addMotion("wordRight", "selectWordRight", jump(wordRight));
	addMotion("home", "selectHome", toRowStart);
	addMotion("end", "selectEnd", toRowEnd);
	addMotion("docStart", "selectDocStart", jump(docStart));
	addMotion("docEnd", "selectDocEnd", jump(docEnd));
	addMotion("subwordLeft", "selectSubwordLeft", jump(subwordLeft));
	addMotion("subwordRight", "selectSubwordRight", jump(subwordRight));
	const scroll = (lines: int32, pages: int32): Command => (e: Editor, cx: Context): void => {
		cx.scrollRows(lines + pages * cx.pageRows());
	};
	table.set("scrollLineUp", scroll(-1, 0));
	table.set("scrollLineDown", scroll(1, 0));
	table.set("scrollPageUp", scroll(0, -1));
	table.set("scrollPageDown", scroll(0, 1));
	table.set("toggleWrap", (e: Editor, cx: Context): void => { cx.toggleWrap(); });
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { heads, runner } from "./testing";

	test "left and right step clusters and collapse a selection first" {
		const run = runner([addMotionCommands]);
		const e = editorAt("a😀b", [1]);
		run(e, "right");
		assert heads(e) == "5";
		run(e, "selectLeft");
		assert heads(e) == "5-1";
		run(e, "right");
		assert heads(e) == "5";
	}

	test "up and down keep the goal column across a short line" {
		const run = runner([addMotionCommands]);
		const e = editorAt("abcdef\nab\nabcdef", [5]);
		run(e, "down");
		assert heads(e) == "9";
		run(e, "down");
		assert heads(e) == "15";
		run(e, "up");
		run(e, "up");
		assert heads(e) == "5";
		run(e, "up");
		assert heads(e) == "0";
	}

	test "up and down move by wrapped rows and keep the cell within the row" {
		const run = runner([addMotionCommands]);
		const e = editorAt("one two three four\nab", [2]);
		run(e, "toggleWrap");
		run(e, "down");
		assert heads(e) == "10";
		run(e, "down");
		assert heads(e) == "16";
		run(e, "down");
		assert heads(e) == "21";
		run(e, "up");
		run(e, "up");
		assert heads(e) == "10";
		run(e, "toggleWrap");
		run(e, "up");
		assert heads(e) == "0";
	}

	test "home and end stop at the wrapped row's ends before the line's" {
		const run = runner([addMotionCommands]);
		const e = editorAt("aaaa bbbb cccc", [7]);
		run(e, "toggleWrap");
		run(e, "end");
		assert heads(e) == "9";
		run(e, "end");
		assert heads(e) == "14";
		run(e, "home");
		assert heads(e) == "10";
		run(e, "home");
		assert heads(e) == "0";
		run(e, "selectEnd");
		assert heads(e) == "0-4";
	}

	test "home from inside the indent goes to the line start" {
		const run = runner([addMotionCommands]);
		const e = editorAt("\t\tab", [1]);
		run(e, "home");
		assert heads(e) == "0";
		run(e, "home");
		assert heads(e) == "2";
	}

	test "home, end, word and document motions, and their select forms keep the anchor" {
		const run = runner([addMotionCommands]);
		const e = editorAt("\tfoo bar\nbaz", [5]);
		run(e, "home");
		assert heads(e) == "1";
		run(e, "home");
		assert heads(e) == "0";
		run(e, "end");
		assert heads(e) == "8";
		run(e, "selectHome");
		assert heads(e) == "8-1";
		run(e, "wordRight");
		assert heads(e) == "4";
		run(e, "selectWordLeft");
		assert heads(e) == "4-1";
		run(e, "docEnd");
		assert heads(e) == "12";
		run(e, "selectDocStart");
		assert heads(e) == "12-0";
		run(e, "selectEnd");
		assert heads(e) == "12-8";
		run(e, "selectWordRight");
		assert heads(e) == "12-9";
		run(e, "docStart");
		assert heads(e) == "0";
	}

	test "page motions move by the context's page rows and keep the goal column" {
		const run = runner([addMotionCommands]);
		const e = editorAt("a\nb\nc\nd", [1]);
		run(e, "pageDown");
		assert heads(e) == "5";
		run(e, "selectPageDown");
		assert heads(e) == "5-7";
		run(e, "pageUp");
		assert heads(e) == "3";
	}

	test "subword motions stop inside identifiers" {
		const run = runner([addMotionCommands]);
		const e = editorAt("fooBar_baz", [0]);
		run(e, "subwordRight");
		assert heads(e) == "3";
		run(e, "selectSubwordRight");
		assert heads(e) == "3-6";
		run(e, "subwordLeft");
		assert heads(e) == "3";
	}

	test "scroll commands hand rows to the context and leave the selection alone" {
		const scrolled: int32[] = [];
		const run = runner([addMotionCommands], [], null, scrolled);
		const e = editorAt("a\nb\nc", [2]);
		run(e, "scrollLineDown");
		run(e, "scrollLineUp");
		run(e, "scrollPageDown");
		run(e, "scrollPageUp");
		assert scrolled.length == 4;
		assert scrolled[0] == 1 && scrolled[1] == -1 && scrolled[2] == 2 && scrolled[3] == -2;
		assert heads(e) == "2";
	}
}
