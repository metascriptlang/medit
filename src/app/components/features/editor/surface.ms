import { Accessor } from "../../../../../../neon/src/core/signal";
import { Document } from "../../../../model/core/document";
import { Frame, Spot, gutterWidth, spotOf } from "../../../../view/frame";
import { Grid } from "../../ui/grid";

export struct Area {
	width: float64;
	height: float64;
}

// What a popup over the text places itself by: the frame shown, the grid's cells and the area's size.
export interface Surface {
	doc: Document;
	frame: Accessor<Frame>;
	grid: Accessor<Grid>;
	area: Accessor<Area>;
}

export struct Anchor {
	x: float64;
	row: int32;
}

// Where `offset` is drawn: the left of its cell and its frame row, or null off the frame or
// before the grid is measured.
export function anchorOf(doc: Document, f: Frame, grid: Grid, offset: int32): Anchor | null {
	if (grid.cellWidth <= 0) { return null; }
	const spot = f.spotOf(doc, offset);
	if (spot === null) { return null; }
	return { x: (gutterWidth(doc.lineCount()) + (spot as Spot).cell) * grid.cellWidth, row: (spot as Spot).row };
}

when (testBuild) {
	import { Inlay } from "../../../../model/assist/inlays";
	import { Viewport } from "../../../../view/viewport";
	import { framed } from "../../../../view/frame";

	test "an offset is anchored after the gutter in its row, and nowhere off the frame or unmeasured" {
		const doc = new Document("ab\ncd\nef\n");
		const view: Viewport = { line: 1, sub: 0, left: 0, rows: 1, cols: 20, pending: 0 };
		const f: Frame = { view, rows: framed(doc, view, 0, (line: int32): Inlay[] => []), inlays: [], folds: [], origin: 0 };
		const a = anchorOf(doc, f, { cellWidth: 10, rowHeight: 20 }, 4) as Anchor;
		assert a.row == 0 && a.x == (gutterWidth(4) + 1) * 10;
		assert anchorOf(doc, f, { cellWidth: 10, rowHeight: 20 }, 0) === null;
		assert anchorOf(doc, f, { cellWidth: 0, rowHeight: 0 }, 4) === null;
	}
}
