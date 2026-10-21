import { cellsIn, clusterCellsIn, nextClusterIn } from "../text/clusters";

const ELLIPSIS = "…";

export function cellsOf(text: string): int32 {
	const bytes = text.asBytes();
	return cellsIn(bytes, 0, bytes.length as int32, 0);
}

// The text cut to `cells` columns, its last kept column an ellipsis when it does not fit whole;
// a wide cluster that would straddle the cut is dropped, so the result may be a column short.
export function clipped(text: string, cells: int32): string {
	if (cells <= 0) { return ""; }
	const bytes = text.asBytes();
	const total = bytes.length as int32;
	if (cellsIn(bytes, 0, total, 0) <= cells) { return text; }
	let at = 0;
	let column = 0;
	while (at < total) {
		const width = clusterCellsIn(bytes, at, column);
		if (column + width > cells - 1) { break; }
		column += width;
		at = nextClusterIn(bytes, at);
	}
	return text.byteSlice(0, at) + ELLIPSIS;
}

// The first row shown so that `selected` is in view, moving the window as little as it can.
export function scrolledTop(top: int32, selected: int32, count: int32, total: int32): int32 {
	let next = Math.min(top, Math.max(0, total - count));
	if (selected < next) { next = selected; }
	if (selected >= next + count) { next = selected - count + 1; }
	return Math.max(0, next);
}

test "a wide cluster takes two cells and a combining mark none" {
	assert cellsOf("") == 0;
	assert cellsOf("abc") == 3;
	assert cellsOf("中文") == 4;
	assert cellsOf("é") == 1;
	assert cellsOf("👩‍💻x") == 3;
}

test "a clipped text ends in an ellipsis inside its cells and never splits a cluster" {
	assert clipped("short", 5) == "short";
	assert clipped("longer", 5) == "long…";
	assert clipped("anything", 0) == "" && clipped("anything", -3) == "";
	assert clipped("中文字", 4) == "中…";
	assert cellsOf(clipped("中文字", 5)) == 5;
	assert clipped("aébc", 3) == "aé…";
}

test "the window follows the selection and moves as little as it can" {
	assert scrolledTop(0, 13, 12, 20) == 2;
	assert scrolledTop(5, 3, 12, 20) == 3;
	assert scrolledTop(9, 9, 12, 15) == 3;
	assert scrolledTop(4, 6, 12, 20) == 4;
	assert scrolledTop(0, 0, 12, 0) == 0;
}
