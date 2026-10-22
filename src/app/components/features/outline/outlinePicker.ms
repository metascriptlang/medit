import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Outline, OutlineRow } from "../../../../model/assist/outline";
import { symbolTone } from "../../../../view/kinds";
import { colorOf } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { matchedSpans } from "../../content/rowSpans";

const MIN_COLUMNS: int32 = 30;
const MAX_COLUMNS: int32 = 70;
const INDENT = "  ";

function labelOf(outline: Outline, row: OutlineRow): string {
	const item = outline.item(row.index);
	return INDENT.repeat(item.depth) + item.name;
}

export function outlineColumns(outline: Outline): int32 {
	let widest = MIN_COLUMNS;
	for (const row of outline.rows()) { widest = Math.max(widest, cellsOf(labelOf(outline, row))); }
	return Math.min(MAX_COLUMNS, widest);
}

// A symbol indented by its depth in its kind's colour, the matched characters underlined.
export function outlineRow(outline: Outline, k: int32, columns: int32): Row {
	const listed = outline.rows()[k];
	const item = outline.item(listed.index);
	const color = colorOf(symbolTone(item.kind));
	const base: Style = { color };
	const matched: Style = { color, textDecorationLine: "underline", textDecorationColor: color };
	const indent = INDENT.repeat(item.depth);
	const spans: TextSpan[] = [{ text: indent, style: base }];
	matchedSpans(clipped(item.name, columns - cellsOf(indent)), listed.positions, 0, base, matched, spans);
	return { spans };
}

when (testBuild) {
	import { Editor } from "../../../../model/core/editor";
	import { Document } from "../../../../model/core/document";
	import { OutlineItem, SymbolProvider } from "../../../../model/assist/outline";
	import { Tone } from "../../../../view/tone";

	test "rows indent by depth, take the kind's colour and underline the matched characters" {
		let answer: (found: OutlineItem[] | null) => void = (found: OutlineItem[] | null): void => {};
		const provider: SymbolProvider = {
			ask: (done: (found: OutlineItem[] | null) => void): int32 => {
				answer = done;
				return 1;
			},
			cancel: (id: int32): void => {},
		};
		const outline = new Outline(new Editor(new Document("class Shape { draw() {} }")), provider, (m: string): void => {}, (): void => {});
		outline.open();
		answer([{ name: "Shape", kind: 5, depth: 0, from: 0, to: 25 }, { name: "draw", kind: 6, depth: 1, from: 14, to: 23 }]);
		outline.search("dw");
		assert outlineColumns(outline) == MIN_COLUMNS;
		const rows = [outlineRow(outline, 0, 30), outlineRow(outline, 1, 30)];
		assert rows[0].spans[1].text == "Shape" && rows[0].spans[1].style.color == colorOf(Tone.Type);
		const draw = rows[1].spans;
		assert draw[0].text == "  " && draw[1].text == "d" && draw[1].style.textDecorationLine == "underline";
		assert draw[2].text == "ra" && draw[3].text == "w" && draw[3].style.color == colorOf(Tone.Function);
	}
}
