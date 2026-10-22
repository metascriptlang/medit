import { Accessor } from "../../../../../neon/src/core/signal";
import { createContext, useContext } from "../../../../../neon/src/render/context";
import { PixelRatio } from "../../../../../neon/src/api/pixelRatio";
import { ViewHandle } from "../../../../../neon/src/components/primitives";
import { FONT_SIZE } from "../../theme";

const PROBE = "MMMMMMMMMM";

export struct Grid {
	cellWidth: float64;
	rowHeight: float64;
}

export interface GridScope {
	grid: Accessor<Grid>;
}

export const GridContext = createContext<GridScope>();

export function useGrid(): Accessor<Grid> {
	return useContext(GridContext).grid;
}

export function measuredGrid(handle: ViewHandle): Grid {
	const probe = handle.measureText(PROBE, { fontSize: FONT_SIZE });
	const ratio = PixelRatio.get();
	return {
		cellWidth: Math.round(probe.width / PROBE.length * ratio) / ratio,
		rowHeight: Math.round(probe.height * ratio) / ratio,
	};
}

export function columnsIn(width: float64, grid: Grid): int32 {
	return grid.cellWidth <= 0 ? 0 : Math.max(0, Math.floor(width / grid.cellWidth) as int32);
}

when (testBuild) {
	import { NeonNode } from "../../../../../neon/src/render/node";
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { HostNode, mockHost, mockNode, mockToString, render } from "../../../../../neon/src/render/host";
	import { Text } from "../../../../../neon/src/components/primitives";

	function CellReader(): NeonNode {
		const grid = useGrid();
		return <Text>{`${grid().cellWidth}x${grid().rowHeight}`}</Text>;
	}

	test "a component under the grid's provider reads the grid and follows it" {
		const [grid, setGrid] = createSignal<Grid>({ cellWidth: 8, rowHeight: 18 });
		const root = mockNode("root");
		render(<GridContext value={{ grid }}><CellReader /></GridContext>, mockHost(), root as unknown as HostNode);
		flush();
		assert mockToString(root).includes("8x18");
		setGrid({ cellWidth: 9, rowHeight: 20 });
		flush();
		assert mockToString(root).includes("9x20");
	}

	test "the columns that fit a width are whole cells, none before the grid is measured" {
		assert columnsIn(100, { cellWidth: 8, rowHeight: 18 }) == 12;
		assert columnsIn(100, { cellWidth: 0, rowHeight: 0 }) == 0;
		assert columnsIn(-4, { cellWidth: 8, rowHeight: 18 }) == 0;
	}
}
