import { Bias, Document } from "../model/core/document";
import { Editor } from "../model/core/editor";
import { Sel, cursorAt, end, primaryRange, span, start } from "../model/core/selection";
import { addPrimary, lineSpan, replacePrimary, wordSpan } from "./shared";

export struct Gesture {
	origin: Sel;
	version: int32;
	clicks: int32;
}

function unitOf(doc: Document, offset: int32, clicks: int32): Sel {
	return match (clicks) {
		2 => wordSpan(doc, offset),
		_ when clicks >= 3 => lineSpan(doc, offset),
		_ => cursorAt(offset),
	};
}

export function press(
	e: Editor,
	offset: int32,
	clicks: int32,
	extend: boolean,
	add: boolean,
): Gesture {
	const anchor = e.selections.primaryRange().anchor;
	if (extend) {
		replacePrimary(e, span(anchor, offset));
		return { origin: cursorAt(anchor), version: e.doc.version(), clicks: 1 };
	}
	const unit = unitOf(e.doc, offset, clicks);
	if (add) { addPrimary(e, unit); }
	else { e.select({ ranges: [unit], primary: 0 }); }
	return { origin: unit, version: e.doc.version(), clicks };
}

export function drag(e: Editor, g: Gesture, offset: int32): void {
	const from = e.doc.offsetSince(g.version, g.origin.start(), Bias.Right);
	const to = e.doc.offsetSince(g.version, g.origin.end(), Bias.Left);
	if (from === null || to === null) { return; }
	const unit = unitOf(e.doc, offset, g.clicks);
	const forward = unit.end() >= (to as int32);
	const anchor = forward ? from as int32 : Math.max(from as int32, to as int32);
	replacePrimary(e, span(anchor, forward ? unit.end() : unit.start()));
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { heads } from "./testing";

	test "a double-click drag selects whole words" {
		const e = editorAt("one two three", [0]);
		const g = press(e, 5, 2, false, false);
		assert heads(e) == "4-7";
		drag(e, g, 10);
		assert heads(e) == "4-13";
		drag(e, g, 1);
		assert heads(e) == "7-0";
	}

	test "alt-click adds a cursor and shift-click extends the primary" {
		const e = editorAt("abcdef", [1]);
		const _a = press(e, 4, 1, false, true);
		assert heads(e) == "1,4";
		assert e.selections.primary == 1;
		const _b = press(e, 6, 1, true, false);
		assert heads(e) == "1,4-6";
	}

	test "a triple-click selects the line with its break and a drag extends by lines" {
		const e = editorAt("one\ntwo\nthree", [0]);
		const g = press(e, 5, 3, false, false);
		assert heads(e) == "4-8";
		drag(e, g, 10);
		assert heads(e) == "4-13";
		drag(e, g, 1);
		assert heads(e) == "8-0";
	}

	test "a drag goes on from its text when another editor edits before it, and stays inside a file that got shorter" {
		const e = editorAt("one two three", [0]);
		const other = new Editor(e.doc);
		const g = press(e, 5, 2, false, false);
		other.replaceSelections("0 ");
		drag(e, g, 12);
		assert heads(e) == "6-15";
		other.select({ ranges: [span(0, 15)], primary: 0 });
		other.replaceSelections("0");
		drag(e, g, 0);
		assert heads(e) == "1";
	}
}
