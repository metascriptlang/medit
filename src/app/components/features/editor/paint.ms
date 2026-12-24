import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Severity } from "../../../../model/assist/diagnostics";
import { Piece } from "../../../../view/wrap";
import { Shade, Spot, Stripe } from "../../../../view/frame";
import { FADED_ALPHA, Look } from "../../../theme";
import { Box } from "../../ui/overlay";
import { Row } from "../../content/lineRow";

const CARET_WIDTH: float64 = 2;

export struct ShadeBox {
	box: Box;
	color: string;
}

function styleOf(look: Look, p: Piece): Style {
	if (p.hint) { return { color: look.muted }; }
	const color = look.tone(p.tone) + (p.faded ? FADED_ALPHA : "");
	if (p.underline === null) { return { color }; }
	return {
		color,
		textDecorationLine: "underline",
		textDecorationStyle: "wavy",
		textDecorationColor: look.severity(p.underline as Severity),
	};
}

export function textRow(look: Look, pieces: Readonly<Span<Piece>>): Row {
	const spans: TextSpan[] = [];
	for (const p of pieces) { spans.push({ text: p.text, style: styleOf(look, p) }); }
	return { spans };
}

export function gutterRow(look: Look, text: string, current: boolean): Row {
	return { spans: [{ text, style: { color: current ? look.currentNumber : look.muted } }] };
}

function shadeColor(look: Look, shade: Shade): string {
	return match (shade) {
		Shade.Line => look.currentLine,
		Shade.Fold => look.field,
		Shade.Read => look.readHighlight,
		Shade.Write => look.writeHighlight,
		Shade.Match => look.match,
		Shade.Bracket => look.bracket,
		Shade.Selection => look.selection,
	};
}

// Where a stripe is drawn over text starting at `textX`.
export function stripeBox(look: Look, s: Stripe, textX: float64, cellWidth: float64, rowHeight: float64): ShadeBox {
	return { box: { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: s.cells * cellWidth, height: rowHeight }, color: shadeColor(look, s.shade) };
}

export function caretBox(s: Spot, textX: float64, cellWidth: float64, rowHeight: float64): Box {
	return { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: CARET_WIDTH, height: rowHeight };
}

when (testBuild) {
	import { Tone } from "../../../../view/tone";
	import { CURRENT_NUMBER, DEFAULT_LOOK, MATCH, MUTED, colorOf, severityColor } from "../../../theme";

	test "a piece takes its tone's colour, faded and wavy-underlined by its diagnostic, a hint muted" {
		const plain: Piece = { text: "x", tone: Tone.Keyword, faded: false, underline: null, hint: false };
		const row = textRow(DEFAULT_LOOK, [plain, { ...plain, faded: true, underline: Severity.Error }, { ...plain, hint: true }]);
		const s = row.spans;
		assert (s[0].style as Style).color == colorOf(Tone.Keyword) && (s[0].style as Style).textDecorationLine === null;
		assert (s[1].style as Style).color == colorOf(Tone.Keyword) + FADED_ALPHA && (s[1].style as Style).textDecorationStyle == "wavy";
		assert (s[1].style as Style).textDecorationColor == severityColor(Severity.Error) && (s[2].style as Style).color == MUTED;
	}

	test "stripes and carets are placed in cells after the gutter, each shade in its colour" {
		const m = stripeBox(DEFAULT_LOOK, { row: 2, cell: 3, cells: 4, shade: Shade.Match }, 60, 10, 20);
		assert m.box.x == 90 && m.box.y == 40 && m.box.width == 40 && m.box.height == 20 && m.color == MATCH;
		const c = caretBox({ row: 1, cell: 0 }, 60, 10, 20);
		assert c.x == 60 && c.y == 20 && c.width == CARET_WIDTH;
		assert (gutterRow(DEFAULT_LOOK, "  1 ▾ ", true).spans[0].style as Style).color == CURRENT_NUMBER;
	}
}
