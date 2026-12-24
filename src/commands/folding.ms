import { Editor } from "../model/core/editor";
import { Command, CommandTable, Context } from "./context";

function foldingTo(level: int32): Command {
	return (e: Editor, cx: Context): void => { const _folded = cx.folds.foldAtLevel(e, level); };
}

export function addFoldingCommands(table: CommandTable): void {
	table.set("fold", (e: Editor, cx: Context): void => { const _folded = cx.folds.fold(e); });
	table.set("foldRecursive", (e: Editor, cx: Context): void => { const _folded = cx.folds.foldRecursive(e); });
	table.set("foldAll", (e: Editor, cx: Context): void => { const _folded = cx.folds.foldAll(e); });
	table.set("unfoldLines", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldLines(e); });
	table.set("unfoldRecursive", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldRecursive(e); });
	table.set("unfoldAll", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldAll(e); });
	table.set("toggleFold", (e: Editor, cx: Context): void => { const _toggled = cx.folds.toggleFold(e); });
	for (let level = 1; level <= 9; level++) { table.set(`foldAtLevel${level}`, foldingTo(level)); }
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { addHistoryCommands } from "./history";
	import { addMotionCommands } from "./motions";
	import { addTypingCommands } from "./typing";
	import { heads, runner } from "./testing";

	test "up and down step over a folded block, and left and right jump across its placeholder" {
		const run = runner([addFoldingCommands, addMotionCommands, addTypingCommands, addHistoryCommands]);
		const text = "a {\n  b\n  c\n}\nd";
		const e = editorAt(text, [0]);
		run(e, "fold");
		assert heads(e) == "0";
		run(e, "down");
		assert heads(e) == "14";
		run(e, "up");
		assert heads(e) == "0";
		run(e, "end");
		assert heads(e) == "13";
		run(e, "left");
		assert heads(e) == "12";
		run(e, "left");
		assert heads(e) == "3";
		run(e, "right");
		assert heads(e) == "12";
		run(e, "home");
		assert heads(e) == "0";
	}

	test "backspace after a folded block deletes what it hides, and unfolding brings the lines back" {
		const run = runner([addFoldingCommands, addMotionCommands, addTypingCommands, addHistoryCommands]);
		const e = editorAt("a {\n  b\n}\nc", [0]);
		run(e, "toggleFold");
		run(e, "down");
		run(e, "up");
		run(e, "end");
		run(e, "left");
		run(e, "backspace");
		assert e.doc.text() == "a {}\nc" && heads(e) == "3";
		run(e, "undo");
		run(e, "unfoldAll");
		run(e, "foldAtLevel1");
		run(e, "unfoldLines");
		run(e, "foldRecursive");
		run(e, "unfoldRecursive");
		assert heads(e) == "8";
		run(e, "foldAll");
		run(e, "down");
		assert heads(e) == "11";
	}
}
