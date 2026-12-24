import { Anchor, Bias, Document } from "./core/document";
import { Editor } from "./core/editor";
import { Sel, cursorAt } from "./core/selection";

export function editorAt(text: string, offsets: Readonly<Span<int32>>): Editor {
	const e = new Editor(new Document(text));
	const ranges: Sel[] = [];
	for (const o of offsets) { ranges.push(cursorAt(o)); }
	e.select({ ranges, primary: 0 });
	return e;
}

export function placesHeld(doc: Document): int32 {
	const taken: Anchor[] = [doc.anchor(0, Bias.Left)];
	while (taken[taken.length - 1].generation > 0) { taken.push(doc.anchor(0, Bias.Left)); }
	const held = taken[taken.length - 1].slot + 1 - (taken.length as int32);
	for (const a of taken) { doc.release(a); }
	return held;
}
