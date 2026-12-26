import { Document } from "../model/core/document";
import { Sel, Selections, end, isEmpty, primaryRange, span, start } from "../model/core/selection";
import { Inlay } from "../model/assist/inlays";
import { Occurrence } from "../model/assist/occurrences";
import { Diagnostic, Severity } from "../model/assist/diagnostics";
import { Toggle } from "../model/navigation/folds";
import { Fold, foldsWithin, lineAfter, shownLine } from "../model/navigation/foldQueries";
import { Syntax } from "../syntax/syntax";
import { Tone } from "./tone";
import { Viewport } from "./viewport";
import { Mark, Piece, VisualRow, cellIn, holds, rowCells, rowPieces, rowsOf } from "./wrap";

const MIN_DIGITS: int32 = 3;
const GUTTER_GAP: int32 = 3;
const FOLDED = "▸";
const OPEN = "▾";

export function gutterWidth(lineCount: int32): int32 {
	return Math.max(MIN_DIGITS, `${lineCount}`.length as int32) + GUTTER_GAP;
}

export function toggleCell(lineCount: int32): int32 { return gutterWidth(lineCount) - 2; }

function blankAbove(row: int32): VisualRow { return { line: 0, from: 0, to: 0, cell: row, last: false }; }

// The visual rows a viewport shows, from its top line and row down to its last row.
export function framed(
	doc: Document,
	view: Viewport,
	wrapWidth: int32,
	lineInlays: (line: int32) => Inlay[],
	folds: Fold[] = [],
): VisualRow[] {
	const out: VisualRow[] = [];
	const full = (): boolean => (out.length as int32) >= view.rows;
	const top = doc.shownLine(folds, Math.min(view.line, doc.lineCount() - 1));
	for (let above = view.sub; above < 0; above++) { out.push(blankAbove(above)); }
	for (let line = top; line < doc.lineCount() && !full(); line = doc.lineAfter(folds, line)) {
		const lineRows = rowsOf(doc, line, wrapWidth, wrapWidth > 0 ? lineInlays(line) : [], folds);
		const first = line == top ? Math.max(0, view.sub) : 0;
		for (let k = first; k < (lineRows.length as int32) && !full(); k++) {
			out.push(lineRows[k]);
		}
	}
	return out;
}

// What the editor shows: the viewport, its rows, and the inlay hints and folds over them.
// `origin` numbers the first row so that a row keeps its number while a scroll moves it.
export struct Frame {
	view: Viewport;
	rows: VisualRow[];
	inlays: Inlay[];
	folds: Fold[];
	origin: int32;
}

function sameStart(a: VisualRow, b: VisualRow): boolean { return a.line == b.line && a.cell == b.cell; }

// The number of the first of `rows` after `prev`: moved by as many rows as a scroll moved the
// rows the two share, else past every number `prev` used.
export function originAfter(prev: Frame | null, rows: VisualRow[]): int32 {
	if (prev === null) { return 0; }
	const p = prev as Frame;
	if (rows.length == 0 || p.rows.length == 0) { return p.origin; }
	for (let k = 0; k < (p.rows.length as int32); k++) {
		if (sameStart(p.rows[k], rows[0])) { return p.origin + k; }
	}
	for (let k = 1; k < (rows.length as int32); k++) {
		if (sameStart(rows[k], p.rows[0])) { return p.origin - k; }
	}
	return p.origin + (p.rows.length as int32);
}

export function firstOffset(this f: Frame): int32 { return f.rows.length > 0 ? f.rows[0].from : 0; }

export function lastOffset(this f: Frame): int32 { return f.rows.length > 0 ? f.rows[f.rows.length - 1].to : 0; }

// The first row holding `offset`, or -1 when no row of the frame holds it.
export function rowHolding(this f: Frame, offset: int32): int32 {
	for (let k = 0; k < (f.rows.length as int32); k++) {
		if (f.rows[k].holds(offset)) { return k; }
	}
	return -1;
}

// The cell of `offset` in row `k`, counted from the viewport's left edge.
export function cellOf(this f: Frame, doc: Document, k: int32, offset: int32): int32 {
	return cellIn(doc, f.rows[k], offset, f.inlays, f.folds) - f.view.left;
}

export struct Spot {
	row: int32;
	cell: int32;
}

// Where `offset` is shown, its cell clamped to the left edge, or null when it is off the frame.
export function spotOf(this f: Frame, doc: Document, offset: int32): Spot | null {
	const row = f.rowHolding(offset);
	if (row < 0) { return null; }
	return { row, cell: Math.max(0, f.cellOf(doc, row, offset)) };
}

export function widest(this f: Frame, doc: Document): int32 {
	let most = 0;
	for (const r of f.rows) { most = Math.max(most, rowCells(doc, r, f.inlays, f.folds)); }
	return most;
}

// The tones of the frame's text, asked of the syntax once and around its hidden folds.
export function frameTones(doc: Document, f: Frame, syntax: Syntax | null): Tone[] {
	if (syntax === null) { return []; }
	const top = f.firstOffset();
	const bottom = f.lastOffset();
	let tones: Tone[] = [];
	let from = top;
	for (const h of foldsWithin(f.folds, top, bottom)) {
		tones = tones.concat((syntax as Syntax).tonesIn(doc, from, Math.max(from, h.from)));
		from = Math.max(from, h.to);
	}
	return tones.concat((syntax as Syntax).tonesIn(doc, from, Math.max(from, bottom)));
}

// An unnecessary piece fades, and keeps its underline only when it is a warning or worse.
export function marksOf(diagnostics: Diagnostic[]): Mark[] {
	return diagnostics.map((d: Diagnostic): Mark => {
		const drawn = !d.unnecessary || d.severity <= Severity.Warning;
		return { from: d.from, to: d.to, faded: d.unnecessary, underline: drawn ? d.severity : null };
	});
}

export function textPieces(doc: Document, f: Frame, k: int32, tones: Tone[], marks: Mark[]): Vec<Piece> {
	return rowPieces(doc, f.rows[k], f.view.left, f.view.cols, tones, f.firstOffset(), marks, f.inlays, f.folds);
}

// A row's gutter: its line number on the line's first row, then the fold toggle there.
export function gutterText(lineCount: int32, r: VisualRow, toggle: Toggle): string {
	const number = r.cell == 0 ? `${r.line + 1}` : "";
	const glyph = r.cell != 0 ? " " : match (toggle) {
		Toggle.Folded => FOLDED,
		Toggle.Open => OPEN,
		_ => " ",
	};
	return number.padStart(gutterWidth(lineCount) - GUTTER_GAP, " ") + " " + glyph + " ";
}

// What row `k`'s gutter shows, and whether the row is on the cursor's line: the toggle is offered
// on the cursor's line and wherever `offered` says.
export struct GutterCell {
	text: string;
	current: boolean;
}

export function gutterCell(
	doc: Document,
	f: Frame,
	k: int32,
	currentLine: int32,
	offered: boolean,
	toggleAt: (line: int32, offered: boolean) => Toggle,
): GutterCell {
	const r = f.rows[k];
	const current = r.line == currentLine;
	const toggle = r.cell == 0 ? toggleAt(r.line, current || offered) : Toggle.None;
	return { text: gutterText(doc.lineCount(), r, toggle), current };
}

export enum Shade {
	Line,
	Fold,
	Read,
	Write,
	Match,
	Bracket,
	Selection,
}

// `cells` cells shaded from `cell` on frame row `row`, cells counted from the viewport's left edge.
export struct Stripe {
	row: int32;
	cell: int32;
	cells: int32;
	shade: Shade;
}

function rangeStripes(doc: Document, f: Frame, s: Sel, shade: Shade, out: Stripe[]): void {
	const view = f.view;
	for (let i = 0; i < (f.rows.length as int32); i++) {
		const r = f.rows[i];
		const lo = Math.max(s.start(), r.from);
		const hi = Math.min(s.end(), r.to);
		const newline = r.last && s.start() <= r.to && s.end() > r.to;
		if (lo < hi || (newline && lo <= hi)) {
			const from = cellIn(doc, r, lo, f.inlays, f.folds);
			const to = newline ? rowCells(doc, r, f.inlays, f.folds) + 1 : cellIn(doc, r, hi, f.inlays, f.folds);
			const left = Math.max(from, view.left);
			const right = Math.min(to, view.left + view.cols);
			if (left < right) { out.push({ row: i, cell: left - view.left, cells: right - left, shade }); }
		}
	}
}

// A cell at the start of each fold the frame shows, where its placeholder is.
export function foldStripes(doc: Document, f: Frame): Stripe[] {
	const out: Stripe[] = [];
	const hidden = foldsWithin(f.folds, f.firstOffset(), f.lastOffset());
	for (let i = 0; i < (f.rows.length as int32); i++) {
		const r = f.rows[i];
		for (const h of foldsWithin(hidden, r.from, r.to + 1)) {
			const cell = f.cellOf(doc, i, h.from);
			if (r.holds(h.from) && cell >= 0 && cell < f.view.cols) { out.push({ row: i, cell, cells: 1, shade: Shade.Fold }); }
		}
	}
	return out;
}

export function occurrenceStripes(doc: Document, f: Frame, found: Occurrence[]): Stripe[] {
	const out: Stripe[] = [];
	for (const o of found) { rangeStripes(doc, f, span(o.from, o.to), o.write ? Shade.Write : Shade.Read, out); }
	return out;
}

export function rangesStriped(doc: Document, f: Frame, ranges: Sel[], shade: Shade): Stripe[] {
	const out: Stripe[] = [];
	for (const s of ranges) { rangeStripes(doc, f, s, shade, out); }
	return out;
}

function shown(f: Frame, s: Sel): boolean {
	return s.end() >= f.firstOffset() && s.start() <= f.lastOffset() + 1;
}

// The whole width of each row an empty selection's caret is on.
export function lineStripes(f: Frame, selections: Selections): Stripe[] {
	const out: Stripe[] = [];
	for (const s of selections.ranges) {
		if (!s.isEmpty() || !shown(f, s)) { continue; }
		for (let i = 0; i < (f.rows.length as int32); i++) {
			if (f.rows[i].holds(s.head)) { out.push({ row: i, cell: 0, cells: f.view.cols, shade: Shade.Line }); }
		}
	}
	return out;
}

export function selectionStripes(doc: Document, f: Frame, selections: Selections): Stripe[] {
	const out: Stripe[] = [];
	for (const s of selections.ranges) {
		if (shown(f, s)) { rangeStripes(doc, f, s, Shade.Selection, out); }
	}
	return out;
}

export struct Carets {
	shown: Spot[];
	primary: Spot | null;
}

// A caret at each selection's head the frame shows, and where the primary one is even past the
// left edge, clamped to it.
export function caretsOf(doc: Document, f: Frame, selections: Selections): Carets {
	const head = selections.primaryRange().head;
	const out: Spot[] = [];
	let primary: Spot | null = null;
	for (const s of selections.ranges) {
		if (!shown(f, s)) { continue; }
		for (let i = 0; i < (f.rows.length as int32); i++) {
			if (!f.rows[i].holds(s.head)) { continue; }
			const cell = f.cellOf(doc, i, s.head);
			if (cell >= 0 && cell <= f.view.cols) { out.push({ row: i, cell }); }
			if (s.head == head) { primary = { row: i, cell: Math.max(0, cell) }; }
		}
	}
	return { shown: out, primary };
}

when (testBuild) {
	import { single, cursorAt } from "../model/core/selection";

	function view(line: int32, rows: int32, cols: int32): Viewport {
		return { line, sub: 0, left: 0, rows, cols, pending: 0 };
	}

	function frameOf(doc: Document, v: Viewport, folds: Fold[] = []): Frame {
		return { view: v, rows: framed(doc, v, 0, (line: int32): Inlay[] => [], folds), inlays: [], folds, origin: 0 };
	}

	test "the gutter fits three digits or the line count's, and a toggle sits two cells from its end" {
		assert gutterWidth(9) == 6 && gutterWidth(12345) == 8 && toggleCell(9) == 4;
		const r: VisualRow = { line: 6, from: 0, to: 0, cell: 0, last: true };
		assert gutterText(10, r, Toggle.Open) == "  7 ▾ " && gutterText(10, r, Toggle.Folded) == "  7 ▸ ";
		assert gutterText(10, { ...r, cell: 4 }, Toggle.Open) == "      ";
	}

	test "a frame shows the rows from the viewport's top, as many as fit, skipping folded lines" {
		const doc = new Document("a\nb\nc\nd\ne\n");
		const f = frameOf(doc, view(1, 3, 10));
		assert f.rows.length == 3 && f.rows[0].line == 1 && f.rows[2].line == 3;
		const folded = frameOf(doc, view(0, 3, 10), [{ from: 1, to: 5 }]);
		assert folded.rows[0].line == 0 && folded.rows[1].line == 3;
		assert frameOf(doc, view(9, 3, 10)).rows[0].line == 5;
	}

	test "rows above the first line show nothing, hold no caret, and keep their numbers as they scroll away" {
		const doc = new Document("ab\ncd\n");
		const f = frameOf(doc, { ...view(0, 4, 10), sub: -2 });
		assert f.rows.length == 4 && f.rowHolding(0) == 2 && f.rows[3].line == 1 && f.widest(doc) == 2;
		const toggles = (line: int32, offered: boolean): Toggle => Toggle.Open;
		for (const k of [0, 1] as int32[]) {
			assert gutterCell(doc, f, k, 0, true, toggles).text.trim() == "";
			assert textPieces(doc, f, k, [], [])[0].text == "";
		}
		const everything: Selections = { ranges: [span(0, 5)], primary: 0 };
		assert selectionStripes(doc, f, everything)[0].row == 2 && caretsOf(doc, f, single(0)).shown[0].row == 2;
		assert originAfter({ ...f, origin: 7 }, frameOf(doc, view(0, 4, 10)).rows) == 9;
	}

	test "a scroll moves the frame's numbering with its rows, a jump starts past it" {
		const doc = new Document("a
b
c
d
e
f
g
h
");
		const at = (line: int32, origin: int32): Frame => ({ ...frameOf(doc, view(line, 3, 10)), origin });
		assert originAfter(null, at(2, 0).rows) == 0;
		assert originAfter(at(2, 5), at(3, 0).rows) == 6;
		assert originAfter(at(2, 5), at(0, 0).rows) == 3;
		assert originAfter(at(2, 5), at(2, 0).rows) == 5;
		assert originAfter(at(0, 5), at(6, 0).rows) == 8;
	}

	test "an offset is found on its row and cell, off the frame it is nowhere" {
		const doc = new Document("abc\ndef\nghi\n");
		const f = frameOf(doc, view(1, 2, 10));
		assert f.rowHolding(5) == 0 && f.rowHolding(1) == -1;
		const at = f.spotOf(doc, 6) as Spot;
		assert at.row == 0 && at.cell == 2 && f.spotOf(doc, 0) === null;
		const slid = frameOf(doc, { ...view(1, 2, 10), left: 2 });
		assert (slid.spotOf(doc, 4) as Spot).cell == 0 && slid.cellOf(doc, 0, 4) == -2;
		assert f.widest(doc) == 3 && f.firstOffset() == 4 && f.lastOffset() == 11;
	}

	test "a selection shades across a line break, and a caret line shades its whole row" {
		const doc = new Document("ab\ncd\n");
		const f = frameOf(doc, view(0, 3, 10));
		const across = selectionStripes(doc, f, { ranges: [span(1, 4)], primary: 0 });
		assert across.length == 2 && across[0].cell == 1 && across[0].cells == 2 && across[1].row == 1 && across[1].cells == 1;
		const lines = lineStripes(f, { ranges: [cursorAt(4), span(0, 1)], primary: 0 });
		assert lines.length == 1 && lines[0].row == 1 && lines[0].cells == 10 && lines[0].shade == Shade.Line;
	}

	test "carets show only inside the columns, and the primary is kept clamped to the left edge" {
		const doc = new Document("abcdef\nxy\n");
		const f = frameOf(doc, { ...view(0, 2, 3), left: 2 });
		const c = caretsOf(doc, f, { ranges: [cursorAt(0), cursorAt(3), cursorAt(9)], primary: 0 });
		assert c.shown.length == 2 && c.shown[0].cell == 1 && c.shown[1].row == 1 && c.shown[1].cell == 0;
		const p = c.primary as Spot;
		assert p.row == 0 && p.cell == 0;
		assert caretsOf(doc, frameOf(doc, view(1, 1, 3)), single(0)).primary === null;
	}

	test "a fold shows one marked cell where its placeholder starts" {
		const doc = new Document("f {\n  x\n}\n");
		const f = frameOf(doc, view(0, 3, 20), [{ from: 3, to: 9 }]);
		const marks = foldStripes(doc, f);
		assert marks.length == 1 && marks[0].row == 0 && marks[0].cell == 3 && marks[0].shade == Shade.Fold;
	}

	test "occurrences shade as read or write, and a diagnostic fades only when unnecessary" {
		const doc = new Document("ab ab\n");
		const f = frameOf(doc, view(0, 1, 10));
		const o = occurrenceStripes(doc, f, [{ from: 0, to: 2, write: true }, { from: 3, to: 5, write: false }]);
		assert o.length == 2 && o[0].shade == Shade.Write && o[1].shade == Shade.Read && o[1].cell == 3;
		const d: Diagnostic = {
			from: 0, to: 2, severity: Severity.Hint, message: "", source: "", unnecessary: true, raw: "",
		};
		const m = marksOf([d, { ...d, severity: Severity.Error }]);
		assert m[0].faded && m[0].underline === null && m[1].underline == Severity.Error;
	}

	test "a gutter offers its toggle on the cursor's line or where asked, and marks the cursor's line" {
		const doc = new Document("a
b
c
");
		const f = frameOf(doc, view(0, 3, 20));
		const toggleAt = (line: int32, offered: boolean): Toggle => offered ? Toggle.Open : Toggle.None;
		const here = gutterCell(doc, f, 1, 1, false, toggleAt);
		assert here.current && here.text == gutterText(4, f.rows[1], Toggle.Open);
		assert gutterCell(doc, f, 0, 1, false, toggleAt).text == gutterText(4, f.rows[0], Toggle.None);
		assert !gutterCell(doc, f, 2, 1, true, toggleAt).current && gutterCell(doc, f, 2, 1, true, toggleAt).text == gutterText(4, f.rows[2], Toggle.Open);
	}
}
