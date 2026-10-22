import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Document } from "../../../../model/core/document";
import { Sel, Selections, primaryRange } from "../../../../model/core/selection";
import { Inlay } from "../../../../model/assist/inlays";
import { Occurrence } from "../../../../model/assist/occurrences";
import { Diagnostic, Severity } from "../../../../model/assist/diagnostics";
import { Toggle } from "../../../../model/navigation/folds";
import { Fold } from "../../../../model/navigation/foldQueries";
import { Syntax } from "../../../../syntax/syntax";
import { Viewport } from "../../../../view/viewport";
import { Piece, VisualRow } from "../../../../view/wrap";
import {
	Frame,
	Shade,
	Spot,
	Stripe,
	caretsOf,
	foldStripes,
	frameTones,
	gutterText,
	gutterWidth,
	lineStripes,
	marksOf,
	occurrenceStripes,
	rangesStriped,
	selectionStripes,
	textPieces,
} from "../../../../view/frame";
import {
	CARET,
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
import { Grid } from "../../ui/grid";
import { Row } from "../../content/lineRow";

const CARET_WIDTH: float64 = 2;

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
export function stripeBox(s: Stripe, textX: float64, cellWidth: float64, rowHeight: float64): Box {
	return { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: s.cells * cellWidth, height: rowHeight, color: shadeColor(s.shade) };
}

export function caretBox(s: Spot, textX: float64, cellWidth: float64, rowHeight: float64): Box {
	return { x: textX + s.cell * cellWidth, y: s.row * rowHeight, width: CARET_WIDTH, height: rowHeight, color: CARET };
}

export struct Painted {
	rows: Row[];
	shades: Box[];
	carets: Box[];
	primary: Box | null;
}

export function painted(
	doc: Document,
	selections: Selections,
	marks: Sel[],
	brackets: Sel[],
	occurrences: Occurrence[],
	rows: VisualRow[],
	view: Viewport,
	syntax: Syntax | null,
	diagnostics: Diagnostic[],
	grid: Grid,
	inlays: Inlay[],
	folds: Fold[],
	toggleOf: (line: int32) => Toggle,
): Painted {
	const f: Frame = { view, rows, inlays, folds, origin: 0 };
	const { cellWidth, rowHeight } = grid;
	const textX = gutterWidth(doc.lineCount()) * cellWidth;
	const current = doc.lineOf(selections.primaryRange().head);
	const tones = frameTones(doc, f, syntax);
	const decor = marksOf(diagnostics);
	const out: Row[] = [];
	for (let k = 0; k < (rows.length as int32); k++) {
		const r = rows[k];
		const gutter = gutterRow(gutterText(doc.lineCount(), r, r.cell == 0 ? toggleOf(r.line) : Toggle.None), r.line == current);
		out.push({ spans: gutter.spans.concat(textRow(textPieces(doc, f, k, tones, decor)).spans) });
	}
	const boxes = (stripes: Stripe[]): Box[] => stripes.map((s: Stripe): Box => stripeBox(s, textX, cellWidth, rowHeight));
	const shades = boxes(lineStripes(f, selections)
		.concat(foldStripes(doc, f))
		.concat(occurrenceStripes(doc, f, occurrences))
		.concat(rangesStriped(doc, f, marks, Shade.Match))
		.concat(rangesStriped(doc, f, brackets, Shade.Bracket))
		.concat(selectionStripes(doc, f, selections)));
	const c = caretsOf(doc, f, selections);
	return {
		rows: out,
		shades,
		carets: c.shown.map((s: Spot): Box => caretBox(s, textX, cellWidth, rowHeight)),
		primary: c.primary === null ? null : caretBox(c.primary as Spot, textX, cellWidth, rowHeight),
	};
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
		const b = stripeBox({ row: 2, cell: 3, cells: 4, shade: Shade.Match }, 60, 10, 20);
		assert b.x == 90 && b.y == 40 && b.width == 40 && b.height == 20 && b.color == MATCH;
		const c = caretBox({ row: 1, cell: 0 }, 60, 10, 20);
		assert c.x == 60 && c.y == 20 && c.width == CARET_WIDTH && c.color == CARET;
		assert (gutterRow("  1 ▾ ", true).spans[0].style as Style).color == CURRENT_NUMBER;
	}
}
