import { Editor } from "../model/core/editor";
import { CommandTable, Context } from "./context";

export function addHistoryCommands(table: CommandTable): void {
	table.set("undo", (e: Editor, cx: Context): void => { e.undo(); });
	table.set("redo", (e: Editor, cx: Context): void => { e.redo(); });
	table.set("undoSelection", (e: Editor, cx: Context): void => { e.undoSelection(); });
	table.set("redoSelection", (e: Editor, cx: Context): void => { e.redoSelection(); });
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { heads, runner } from "./testing";

	test "undo and redo step through the edits and leave the selection where each one was" {
		const run = runner([addHistoryCommands]);
		const e = editorAt("ab", [2]);
		e.replaceSelections("c");
		run(e, "undo");
		assert e.doc.text() == "ab" && heads(e) == "2";
		run(e, "redo");
		assert e.doc.text() == "abc" && heads(e) == "3";
		run(e, "redo");
		assert e.doc.text() == "abc";
	}
}
