import { Document } from "../model/core/document";
import { Frame, gutterWidth, toggleCell } from "./frame";
import { offsetIn, shownCellIn, textOffsetIn } from "./wrap";

const CLICKS: int32 = 3;

export function rowAt(y: float64, rowHeight: float64): int32 {
	return Math.floor(Math.max(0, y) / rowHeight) as int32;
}

export function overGutter(x: float64, lineCount: int32, cellWidth: float64): boolean {
	return x >= 0 && x < gutterWidth(lineCount) * cellWidth;
}

// The offset a press at (x, y) puts the caret on: the nearest cell boundary on the row under it,
// the document's end below its last row.
export function offsetAt(doc: Document, f: Frame, x: float64, y: float64, cellWidth: float64, rowHeight: float64): int32 {
	const i = rowAt(y, rowHeight);
	if (f.rows.length == 0) { return doc.length(); }
	const bottom = f.rows[f.rows.length - 1];
	if (i >= (f.rows.length as int32) && bottom.last && bottom.line == doc.lineCount() - 1) { return doc.length(); }
	const cell = Math.round((Math.max(0, x) - gutterWidth(doc.lineCount()) * cellWidth) / cellWidth) as int32;
	return offsetIn(doc, f.rows[Math.min(i, (f.rows.length as int32) - 1)], f.view.left + Math.max(0, cell), f.inlays, f.folds);
}

// The offset of the character under (x, y), or -1 over the gutter, a hint, past a line's end or
// below the last row.
export function offsetUnder(doc: Document, f: Frame, x: float64, y: float64, cellWidth: float64, rowHeight: float64): int32 {
	if (f.rows.length == 0 || cellWidth <= 0) { return -1; }
	const i = rowAt(y, rowHeight);
	const textX = x - gutterWidth(doc.lineCount()) * cellWidth;
	if (i >= (f.rows.length as int32) || textX < 0) { return -1; }
	const r = f.rows[i];
	const shown = shownCellIn(doc, r, f.view.left + (Math.floor(textX / cellWidth) as int32), f.inlays, f.folds);
	if (shown.hintAt >= 0) { return -1; }
	const at = textOffsetIn(doc, r, shown.text, f.folds);
	return at >= r.to ? -1 : at;
}

export enum FoldHit {
	None,
	Toggle,
	Placeholder,
}

// What a press at (x, y) hits that folds: a line's toggle in the gutter (`at` the line), or a
// fold's placeholder in the text (`at` where the fold starts).
export struct FoldPress {
	hit: FoldHit;
	at: int32;
}

export function foldPressAt(doc: Document, f: Frame, x: float64, y: float64, cellWidth: float64, rowHeight: float64): FoldPress {
	const none: FoldPress = { hit: FoldHit.None, at: -1 };
	const i = rowAt(y, rowHeight);
	if (i >= (f.rows.length as int32)) { return none; }
	const r = f.rows[i];
	const cell = Math.floor(Math.max(0, x) / cellWidth) as int32;
	const gutter = gutterWidth(doc.lineCount());
	if (cell < gutter) {
		return cell < toggleCell(doc.lineCount()) || r.cell != 0 ? none : { hit: FoldHit.Toggle, at: r.line };
	}
	const shown = shownCellIn(doc, r, f.view.left + cell - gutter, f.inlays, f.folds);
	return shown.fold ? { hit: FoldHit.Placeholder, at: shown.hintAt } : none;
}

// A press soon after another on the same offset counts on, one to three and round again.
export function clicksAfter(clicks: int32, sinceLast: float64, sameOffset: boolean, multiClickMs: float64): int32 {
	return sinceLast < multiClickMs && sameOffset ? clicks % CLICKS + 1 : 1;
}

// How far a wheel turn slides the text sideways: its horizontal turn, else its vertical one
// with shift held, upwards to the right.
export function sideways(deltaX: float64, deltaY: float64, shift: boolean): float64 {
	return deltaX != 0 ? deltaX : shift ? -deltaY : 0;
}

export struct Fit {
	columns: int32;
	rows: int32;
}

// Whole cells and rows of an area at the device's pixel ratio, at least one row.
export function fitIn(width: float64, height: float64, cellWidth: float64, rowHeight: float64, ratio: float64): Fit {
	const cellPx = Math.round(cellWidth * ratio);
	const rowPx = Math.round(rowHeight * ratio);
	return {
		columns: Math.floor(Math.round(width * ratio) / cellPx) as int32,
		rows: Math.max(1, Math.floor(Math.round(height * ratio) / rowPx) as int32),
	};
}

export struct Cover {
	rows: int32;
	column: int32;
}

// The rows a box over the area's top right covers, if only in part, and the column it covers them from.
export function coverIn(left: float64, bottom: float64, cellWidth: float64, rowHeight: float64, ratio: float64): Cover {
	const cellPx = Math.round(cellWidth * ratio);
	const rowPx = Math.round(rowHeight * ratio);
	return {
		rows: Math.ceil(Math.round(bottom * ratio) / rowPx) as int32,
		column: Math.floor(Math.round(left * ratio) / cellPx) as int32,
	};
}

when (testBuild) {
	import { Fold } from "../model/navigation/foldQueries";
	import { Inlay } from "../model/assist/inlays";
	import { Viewport } from "./viewport";
	import { framed } from "./frame";

	function frameOf(doc: Document, rows: int32, folds: Fold[] = []): Frame {
		const view: Viewport = { line: 0, sub: 0, left: 0, rows, cols: 20, pending: 0 };
		return { view, rows: framed(doc, view, 0, (line: int32): Inlay[] => [], folds), inlays: [], folds, origin: 0 };
	}

	test "a press lands on the nearest cell boundary of its row, and below the last line on the end" {
		const doc = new Document("abc\ndef");
		const f = frameOf(doc, 5);
		assert offsetAt(doc, f, 6 * 10 + 14, 25, 10, 20) == 5;
		assert offsetAt(doc, f, 0, 0, 10, 20) == 0;
		assert offsetAt(doc, f, 6 * 10 + 500, 5, 10, 20) == 3;
		assert offsetAt(doc, f, 0, 300, 10, 20) == doc.length();
		assert offsetAt(doc, frameOf(doc, 0), 0, 0, 10, 20) == doc.length();
	}

	test "a press above the first line lands on the start of the text and folds nothing" {
		const doc = new Document("f {\n  x\n}\n");
		const view: Viewport = { line: 0, sub: -2, left: 0, rows: 5, cols: 20, pending: 0 };
		const f: Frame = { ...frameOf(doc, 5), view, rows: framed(doc, view, 0, (line: int32): Inlay[] => []) };
		assert offsetAt(doc, f, 6 * 10 + 30, 25, 10, 20) == 0 && offsetAt(doc, f, 6 * 10 + 30, 45, 10, 20) == 3;
		assert offsetUnder(doc, f, 6 * 10 + 5, 25, 10, 20) == -1;
		assert foldPressAt(doc, f, 4 * 10 + 5, 25, 10, 20).hit == FoldHit.None;
	}

	test "the character under the pointer is none over the gutter, past the end of a line or below the text" {
		const doc = new Document("abc\ndef");
		const f = frameOf(doc, 5);
		assert offsetUnder(doc, f, 6 * 10 + 15, 25, 10, 20) == 5;
		assert offsetUnder(doc, f, 30, 5, 10, 20) == -1;
		assert offsetUnder(doc, f, 6 * 10 + 35, 5, 10, 20) == -1;
		assert offsetUnder(doc, f, 6 * 10, 300, 10, 20) == -1;
		assert overGutter(59, 2, 10) && !overGutter(60, 2, 10) && !overGutter(-1, 2, 10);
	}

	test "a press on a line's toggle or on a fold's placeholder hits the fold, elsewhere nothing" {
		const doc = new Document("f {\n  x\n}\n");
		const f = frameOf(doc, 5, [{ from: 3, to: 9 }]);
		const toggle = foldPressAt(doc, f, 4 * 10 + 5, 5, 10, 20);
		assert toggle.hit == FoldHit.Toggle && toggle.at == 0;
		assert foldPressAt(doc, f, 15, 5, 10, 20).hit == FoldHit.None;
		const placeholder = foldPressAt(doc, f, (6 + 3) * 10 + 2, 5, 10, 20);
		assert placeholder.hit == FoldHit.Placeholder && placeholder.at == 3;
		assert foldPressAt(doc, f, 6 * 10, 5, 10, 20).hit == FoldHit.None;
		assert foldPressAt(doc, f, 45, 400, 10, 20).hit == FoldHit.None;
	}

	test "presses count one to three on the same spot in time, and start over otherwise" {
		assert clicksAfter(1, 100, true, 400) == 2 && clicksAfter(3, 100, true, 400) == 1 && clicksAfter(2, 100, true, 400) == 3;
		assert clicksAfter(2, 500, true, 400) == 1 && clicksAfter(2, 100, false, 400) == 1;
	}

	test "a wheel slides sideways by its horizontal turn, or its vertical one with shift" {
		assert sideways(2, 5, false) == 2 && sideways(0, 5, true) == -5 && sideways(0, 5, false) == 0;
	}

	test "an area holds whole device-pixel cells and at least one row" {
		const fit = fitIn(805, 395, 8.4, 19.5, 1.25);
		assert fit.columns == 91 && fit.rows == 20;
		assert fitIn(100, 5, 8, 20, 1).rows == 1;
	}

	test "a box covers every row and cell it reaches into" {
		const inside = coverIn(305, 45, 10, 20, 1);
		assert inside.rows == 3 && inside.column == 30;
		const exact = coverIn(240, 40, 8, 20, 1.25);
		assert exact.rows == 2 && exact.column == 30;
		assert coverIn(0, 0, 10, 20, 1).rows == 0;
	}
}
