import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { ProjectSymbol, ProjectSymbols, kindName } from "../../../../model/assist/projectSymbols";
import { MUTED, colorOf } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped, matchedSpans } from "../completion/completionMenu";
import { symbolTone } from "../outline/outlinePicker";

export function symbolRow(s: ProjectSymbol, positions: int32[], path: string, columns: int32): Row {
	const color = colorOf(symbolTone(s.kind));
	const base: Style = { color };
	const matched: Style = { color, textDecorationLine: "underline", textDecorationColor: color };
	const muted: Style = { color: MUTED };
	const spans: TextSpan[] = [];
	let used = matchedSpans(clipped(s.name, columns), positions, 0, base, matched, spans);
	const rest = ` ${kindName(s.kind)}  ${path}:${s.line + 1}`;
	if (used + 2 <= columns) {
		const shown = clipped(rest, columns - used);
		spans.push({ text: shown, style: muted });
		used += cellsOf(shown);
	}
	if (used < columns) { spans.push({ text: " ".repeat(columns - used), style: muted }); }
	return { spans };
}

export function symbolRows(symbols: ProjectSymbols, pathOf: (uri: string) => string, top: int32, count: int32, columns: int32): Row[] {
	const rows: Row[] = [];
	const listed = symbols.rows();
	const end = Math.min(listed.length as int32, top + count);
	for (let k = top; k < end; k++) {
		const s = symbols.symbol(listed[k].index);
		rows.push(symbolRow(s, listed[k].positions, pathOf(s.uri), columns));
	}
	return rows;
}

when (testBuild) {
	import { Tone } from "../../../../view/tone";

	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	test "a symbol row shows the name in its kind's colour, then its kind and place muted, cut to the columns" {
		const s: ProjectSymbol = { name: "Shape", kind: 23, container: "", uri: "file:///p/s.h", line: 4, character: 0 };
		const r = symbolRow(s, [0, 2], "s.h", 30);
		assert textOf(r) == "Shape struct  s.h:5" + " ".repeat(11);
		assert r.spans[0].text == "S" && r.spans[0].style.textDecorationLine == "underline" && r.spans[0].style.color == colorOf(Tone.Type);
		assert r.spans[1].text == "h" && r.spans[1].style.textDecorationLine === undefined;
		assert textOf(symbolRow(s, [], "src/geometry/shapes.h", 16)) == "Shape struct  s…";
	}
}
