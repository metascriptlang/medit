import { Document } from "../../../../model/core/document";
import { Place } from "../../../../model/assist/references";
import { single } from "../../../../model/core/selection";
import { caretPlace } from "../../../../view/status";
import { filePath } from "../../../../lsp/protocol/uri";
import { Look } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";

const MAX_COLUMNS: int32 = 80;
const GAP = "  ";

// Where each place is: line and character in this document, else the other file's path.
function whereOf(doc: Document, p: Place): string {
	if (p.here !== null) { return caretPlace(doc, single((p.here as [int32, int32])[0])); }
	const path = filePath(p.uri);
	return `${path === null ? p.uri : path as string}:${p.line + 1}:${p.character + 1}`;
}

function textOf(doc: Document, p: Place): string {
	if (p.here === null) { return ""; }
	const line = doc.lineOf((p.here as [int32, int32])[0]);
	return doc.slice(doc.lineStart(line), doc.lineEnd(line)).trim();
}

export function whereColumns(doc: Document, places: Place[]): int32 {
	let widest = 0;
	for (const p of places) { widest = Math.max(widest, cellsOf(whereOf(doc, p))); }
	return widest;
}

export function referenceColumns(doc: Document, places: Place[]): int32 {
	let text = 1;
	for (const p of places) { text = Math.max(text, cellsOf(textOf(doc, p))); }
	return Math.min(MAX_COLUMNS, whereColumns(doc, places) + cellsOf(GAP) + text);
}

// Where the place is, muted and padded to `whereWidth`, then its line's text.
export function referenceRow(look: Look, doc: Document, place: Place, whereWidth: int32, columns: int32): Row {
	const label = whereOf(doc, place);
	const where = clipped(label + " ".repeat(Math.max(0, whereWidth - cellsOf(label))), columns);
	const text = clipped(textOf(doc, place), columns - cellsOf(where) - cellsOf(GAP));
	return { spans: [{ text: where + GAP, style: { color: look.muted } }, { text, style: { color: look.foreground } }] };
}

when (testBuild) {
	import { DEFAULT_LOOK } from "../../../theme";
	test "a reference row lines its text up after the widest place" {
		const doc = new Document("let a = 1;\n  a += 2;\n");
		const places: Place[] = [
			{ uri: "file:///p/a.ms", line: 0, character: 4, here: [4, 5] },
			{ uri: "file:///p/b.ms", line: 11, character: 2, here: null },
		];
		const width = whereColumns(doc, places);
		const near = referenceRow(DEFAULT_LOOK, doc, places[0], width, 40);
		assert near.spans[0].text == "1:5" + " ".repeat(width - 3) + "  " && near.spans[1].text == "let a = 1;";
		assert referenceColumns(doc, places) == width + 2 + 10;
	}
}
