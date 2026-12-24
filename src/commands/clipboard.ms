import { Editor } from "../model/core/editor";
import { CommandTable, Context } from "./context";
import { deleteEach, lineSpan } from "./shared";
import { end, isEmpty, start } from "../model/core/selection";

function allEmpty(e: Editor): boolean {
	for (const s of e.selections.ranges) { if (!s.isEmpty()) { return false; } }
	return true;
}

function copied(e: Editor): string {
	const wholeLines = allEmpty(e);
	let parts: Vec<string> = [];
	for (const s of e.selections.ranges) {
		parts.push(wholeLines ? e.doc.line(e.doc.lineOf(s.head)) : e.doc.slice(s.start(), s.end()));
	}
	const joined = parts.join("\n");
	return wholeLines ? joined + "\n" : joined;
}

function copy(e: Editor, cx: Context): void {
	cx.clip.write(copied(e));
}

function cut(e: Editor, cx: Context): void {
	cx.clip.write(copied(e));
	if (allEmpty(e)) { deleteEach(e, "", lineSpan); }
	else { e.replaceSelections(""); }
}

export function paste(e: Editor, pasted: string): void {
	const text = pasted.replaceAll("\r\n", "\n");
	const parts = text.split("\n");
	const count = e.selections.ranges.length;
	const lines = parts.length == count + 1 && parts[count] == "" ? parts.slice(0, count) : parts;
	if (count > 1 && lines.length == count) { e.replaceEach(lines); }
	else { e.replaceSelections(text); }
}

export function addClipboardCommands(table: CommandTable): void {
	table.set("copy", copy);
	table.set("cut", cut);
	table.set("paste", (e: Editor, cx: Context): void => {
		cx.clip.read((text: string): void => { paste(e, text); });
	});
}

when (testBuild) {
	import { span } from "../model/core/selection";
	import { editorAt } from "../model/testing";
	import { addMotionCommands } from "./motions";
	import { addTypingCommands } from "./typing";
	import { heads, runner } from "./testing";

	test "copy with no selection takes the line and paste spreads lines over cursors" {
		const run = runner([addClipboardCommands, addMotionCommands, addTypingCommands]);
		const e = editorAt("one\ntwo", [1]);
		run(e, "copy");
		run(e, "docEnd");
		run(e, "newline");
		run(e, "paste");
		assert e.doc.text() == "one\ntwo\none\n";
		const m = editorAt("x\ny", [1, 3]);
		paste(m, "A\nB");
		assert m.doc.text() == "xA\nyB";
		const w = editorAt("x\ny", [1, 3]);
		paste(w, "A\r\nB\r\n");
		assert w.doc.text() == "xA\nyB";
		assert heads(w) == "2,5";
	}

	test "cut without a selection takes the whole line, with one it takes the selection" {
		const run = runner([addClipboardCommands, addMotionCommands, addTypingCommands]);
		const e = editorAt("one\ntwo\nthree", [5]);
		run(e, "cut");
		assert e.doc.text() == "one\nthree";
		assert heads(e) == "4";
		run(e, "docStart");
		run(e, "paste");
		assert e.doc.text() == "two\none\nthree";
		e.select({ ranges: [span(4, 7)], primary: 0 });
		run(e, "cut");
		assert e.doc.text() == "two\n\nthree";
		assert heads(e) == "4";
		const last = editorAt("a\nb", [3]);
		run(last, "cut");
		assert last.doc.text() == "a\n";
		run(last, "paste");
		assert last.doc.text() == "a\nb\n";
	}
}
