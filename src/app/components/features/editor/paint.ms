import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Severity } from "../../../../model/assist/diagnostics";
import { Piece } from "../../../../view/wrap";
import { Shade, Spot, Stripe } from "../../../../view/frame";
import {
	BRACKET,
	CURRENT_LINE,
	CURRENT_NUMBER,
	FIELD,
	MATCH,
	MUTED,
	READ_HIGHLIGHT,
	WRITE_HIGHLIGHT,
	FADED_ALPHA,
	SELECTION,
	colorOf,
	severityColor,
} from "../../../theme";
import { Box } from "../../ui/overlay";
import { Row } from "../../content/lineRow";

const CARET_WIDTH: float64 = 2;

export struct ShadeBox {
	box: Box;
	color: string;
}

function styleOf(p: Piece): Style {
	if (p.hint) { return { color: MUTED }; }
	const color = colorOf(p.tone) + (p.faded ? FADED_ALPHA : "");
	if (p.underline === null) { return { color }; }
	return {
		color,
		textDecorationLine: "underline",
		textDecorationStyle: "wavy",
		textDecorationColor: severityColor(p.underline as Severity),
	};
}

export function textRow(pieces: Readonly<Span<Piece>>): Row {
	const spans: TextSpan[] = [];
	for (const p of pieces) { spans.push({ text: p.text, style: styleOf(p) }); }
	return { spans };
}

export function gutterRow(text: string, current: boolean): Row {
	return { spans: [{ text, style: { color: current ? CURRENT_NUMBER : MUTED } }] };
}

function shadeColor(shade: Shade): string {
	return match (shade) {
		Shade.Line => CURRENT_LINE,
		Shade.Fold => FIELD,
		Shade.Read => READ_HIGHLIGHT,
		Shade.Write => WRITE_HIGHLIGHT,
		Shade.Match => MATCH,
		Shade.Bracket => BRACKET,
		Shade.Selection => SELECTION,
	};
}

// Where a stripe is drawn over text starting at `textX`.
export function stripeBox(s: Stripe, textX: float64, cellWidth: float64, rowHeight: float64): ShadeBox {
	return { box: { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: s.cells * cellWidth, height: rowHeight }, color: shadeColor(s.shade) };
}

export function caretBox(s: Spot, textX: float64, cellWidth: float64, rowHeight: float64): Box {
	return { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: CARET_WIDTH, height: rowHeight };
}

when (testBuild) {
	import { Tone } from "../../../../view/tone";

	test "a piece takes its tone's colour, faded and wavy-underlined by its diagnostic, a hint muted" {
		const plain: Piece = { text: "x", tone: Tone.Keyword, faded: false, underline: null, hint: false };
		const row = textRow([plain, { ...plain, faded: true, underline: Severity.Error }, { ...plain, hint: true }]);
		const s = row.spans;
		assert (s[0].style as Style).color == colorOf(Tone.Keyword) && (s[0].style as Style).textDecorationLine === null;
		assert (s[1].style as Style).color == colorOf(Tone.Keyword) + FADED_ALPHA && (s[1].style as Style).textDecorationStyle == "wavy";
		assert (s[1].style as Style).textDecorationColor == severityColor(Severity.Error) && (s[2].style as Style).color == MUTED;
	}

	test "stripes and carets are placed in cells after the gutter, each shade in its colour" {
		const m = stripeBox({ row: 2, cell: 3, cells: 4, shade: Shade.Match }, 60, 10, 20);
		assert m.box.x == 90 && m.box.y == 40 && m.box.width == 40 && m.box.height == 20 && m.color == MATCH;
		const c = caretBox({ row: 1, cell: 0 }, 60, 10, 20);
		assert c.x == 60 && c.y == 20 && c.width == CARET_WIDTH;
		assert (gutterRow("  1 ▾ ", true).spans[0].style as Style).color == CURRENT_NUMBER;
	}
}
