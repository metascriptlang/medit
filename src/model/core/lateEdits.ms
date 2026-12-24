import { Bias, Document, Edit } from "./document";
import { Editor, mapThrough } from "./editor";
import { Sel } from "./selection";

export function edited(doc: Document, version: int32, e: Edit): Edit | null {
	const from = doc.offsetSince(version, e.from, Bias.Left);
	const to = doc.offsetSince(version, e.to, Bias.Right);
	if (from === null || to === null) { return null; }
	return { from: from as int32, to: Math.max(from as int32, to as int32), text: e.text };
}

export function overlaps(a: Edit, b: Edit): boolean {
	return a.from < b.to && b.from < a.to || (a.from == a.to && a.from == b.from) || (b.from == b.to && b.from == a.from);
}

// Applies edits that arrive after the completion (a resolved item's extra edits) into its undo
// step when nothing moved the cursors since, keeping the cursors where they are in the text.
export function acceptLater(e: Editor, edits: Edit[], version: int32, group: string): int32 {
	const doc = e.doc;
	const now: Edit[] = [];
	let skipped = 0;
	for (const x of edits) {
		const m = edited(doc, version, x);
		const clear = m !== null && !now.some((o: Edit): boolean => overlaps(m as Edit, o));
		if (clear) { now.push(m as Edit); } else { skipped += 1; }
	}
	if (now.length == 0) { return skipped; }
	now.sort((a: Edit, b: Edit) => a.from - b.from);
	e.begin();
	e.groupAs(group);
	e.awayFromCursors();
	const before = e.selections;
	const applied = e.change(now);
	e.select({
		ranges: before.ranges.map((s: Sel): Sel => ({
			anchor: mapThrough(s.anchor, applied, Bias.Right),
			head: mapThrough(s.head, applied, Bias.Right),
		})),
		primary: before.primary,
	});
	e.end();
	return skipped;
}

when (testBuild) {
	import { cursorAt, primaryRange } from "./selection";

	test "an edit named on an older version maps onto the text as it is now" {
		const d = new Document("abc");
		const v = d.version();
		const _typed = d.splice({ from: 0, to: 0, text: "xx" });
		const m = edited(d, v, { from: 1, to: 2, text: "B" }) as Edit;
		assert m.from == 3 && m.to == 4 && m.text == "B";
	}

	test "edits touching at one point overlap only when one of them is an insertion there" {
		assert overlaps({ from: 1, to: 3, text: "" }, { from: 2, to: 4, text: "" });
		assert !overlaps({ from: 1, to: 2, text: "" }, { from: 2, to: 3, text: "" });
		assert overlaps({ from: 2, to: 2, text: "a" }, { from: 2, to: 3, text: "" });
	}

	test "late edits apply as one step, keep the cursors on their text and skip the overlapping ones" {
		const e = new Editor(new Document("one two"));
		e.select({ ranges: [cursorAt(4)], primary: 0 });
		const v = e.doc.version();
		const skipped = acceptLater(e, [{ from: 0, to: 0, text: "> " }, { from: 0, to: 3, text: "1" }, { from: 1, to: 2, text: "N" }], v, "");
		assert skipped == 1;
		assert e.doc.text() == "> oNe two" && e.selections.primaryRange().head == 6;
		assert e.undo() && e.doc.text() == "one two";
	}

	test "late edits undone from another editor leave its cursor on its text, and a completion's go back to where it was typed" {
		const e = new Editor(new Document("one two three"));
		const other = new Editor(e.doc);
		other.select({ ranges: [cursorAt(8)], primary: 0 });
		const _a = acceptLater(e, [{ from: 0, to: 3, text: "1" }], e.doc.version(), "");
		assert other.selections.primaryRange().head == 6;
		assert other.undo() && other.selections.primaryRange().head == 8;
		e.select({ ranges: [cursorAt(3)], primary: 0 });
		e.begin();
		e.groupAs("completion 1");
		e.replaceSelections("rous");
		e.end();
		const _b = acceptLater(e, [{ from: 13, to: 13, text: "!" }], 2, "completion 1");
		assert e.doc.text() == "onerous two three!";
		assert other.undo() && e.doc.text() == "one two three" && other.selections.primaryRange().head == 3;
	}
}
