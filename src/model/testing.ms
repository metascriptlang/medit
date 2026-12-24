import { Document } from "./core/document";
import { Editor } from "./core/editor";
import { Sel, cursorAt } from "./core/selection";

export function editorAt(text: string, offsets: Readonly<Span<int32>>): Editor {
	const e = new Editor(new Document(text));
	const ranges: Sel[] = [];
	for (const o of offsets) { ranges.push(cursorAt(o)); }
	e.select({ ranges, primary: 0 });
	return e;
}
