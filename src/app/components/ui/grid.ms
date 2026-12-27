import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { createEffect } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { runWithOwner } from "../../../../../neon/src/core/owner";
import { getOwner } from "../../../../../neon/src/core/runtime";
import { onCleanup } from "../../../../../neon/src/core/cleanup";
import { createContext, useContext } from "../../../../../neon/src/render/context";
import { DeclaredFace, faceArrived, fontFaceScope, pendingFaces } from "../../../../../neon/src/render/fontFaceScope";
import { PixelRatio } from "../../../../../neon/src/api/pixelRatio";
import { View, ViewHandle } from "../../../../../neon/src/components/primitives";
import { Look, useLook } from "../../theme";

const PROBE = "MMMMMMMMMM";

export struct Grid {
	cellWidth: float64;
	rowHeight: float64;
	textTop: float64;
}

export interface GridScope {
	grid: Accessor<Grid>;
}

export const GridContext = createContext<GridScope>();

export function useGrid(): Accessor<Grid> {
	return useContext(GridContext).grid;
}

function measuredGrid(handle: ViewHandle, look: Look): Grid {
	const probe = handle.measureText(PROBE, { fontSize: look.fontSize, fontFamily: look.fontFamily });
	const ratio = PixelRatio.get();
	const snapped = (points: float64): float64 => Math.round(points * ratio) / ratio;
	const rowHeight = snapped(look.lineHeight === null ? probe.height : look.lineHeight as float64);
	return {
		cellWidth: snapped(probe.width / PROBE.length),
		rowHeight,
		textTop: look.lineHeight === null ? 0 : snapped((rowHeight - probe.height) / 2),
	};
}

// Gives its children the cells of the look's font, measured once it is laid out and again when a font still on its way arrives or the pixel ratio changes.
export function CellGrid(props: {
	onLayout?: ((e: NeonEvent) => void) | null;
	children: NeonNode;
}): NeonNode {
	const look = useLook();
	const owner = getOwner();
	const [grid, setGrid] = createSignal<Grid>({ cellWidth: 0, rowHeight: 0 });
	const heard = props.onLayout;
	let area: ViewHandle | null = null;
	const measure = (): void => {
		if (area === null) { return; }
		const measured = runWithOwner<Grid>(owner, (): Grid => measuredGrid(area as ViewHandle, look));
		if (measured.cellWidth > 0 && measured.rowHeight > 0) { setGrid(measured); }
	};
	const measureOnceIn = async (face: DeclaredFace): Promise<void> => {
		try { await faceArrived(face); } catch (error) { return; }
		measure();
	};
	for (let scope = useContext(fontFaceScope); scope !== null; scope = scope.parent) {
		for (const face of pendingFaces(scope)) { const _measured = measureOnceIn(face); }
	}
	createEffect<float64>(
		(prev: float64 | null): float64 => PixelRatio.get(),
		(ratio: float64, prev: float64 | null): Cleanup | null => {
			if (prev !== null) { measure(); }
			return null;
		},
	);
	onCleanup((): void => { area = null; });
	return <GridContext value={{ grid }}>
		<View
			style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
			ref={(handle: ViewHandle): void => { area = handle; }}
			onLayout={(e: NeonEvent): void => {
				if (heard !== null) { (heard as (e: NeonEvent) => void)(e); }
				if (grid().cellWidth == 0) { measure(); }
			}}
		>
			{props.children}
		</View>
	</GridContext>;
}

export function columnsIn(width: float64, grid: Grid): int32 {
	return grid.cellWidth <= 0 ? 0 : Math.max(0, Math.floor(width / grid.cellWidth) as int32);
}

when (testBuild) {
	import { flush } from "../../../../../neon/src/core/runtime";
	import { HostNode, mockHost, mockNode, mockToString, render } from "../../../../../neon/src/render/host";
	import { Text } from "../../../../../neon/src/components/primitives";
	import { publishScale } from "../../../../../neon/src/api/dimensions";
	import { VoidWindow } from "./voidWindow";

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

	test "a pane whose pixel ratio changes has the cells of one opened at the new ratio" {
		const grids: Accessor<Grid>[] = [];
		const Opened = (): NeonNode => {
			grids.push(useGrid());
			return <Text>text</Text>;
		};
		const open = (): VoidWindow => new VoidWindow(<CellGrid><Opened /></CellGrid>);
		const first = open();
		const before = grids[0]();
		publishScale(2, 1);
		first.layOut();
		const _second = open();
		const [kept, fresh] = [grids[0](), grids[1]()];
		publishScale(1, 1);
		assert fresh.cellWidth != before.cellWidth;
		assert kept.cellWidth == fresh.cellWidth && kept.rowHeight == fresh.rowHeight, `${kept.cellWidth}x${kept.rowHeight}, ${fresh.cellWidth}x${fresh.rowHeight} in a pane opened at the ratio`;
	}

	test "the columns that fit a width are whole cells, none before the grid is measured" {
		assert columnsIn(100, { cellWidth: 8, rowHeight: 18 }) == 12;
		assert columnsIn(100, { cellWidth: 0, rowHeight: 0 }) == 0;
		assert columnsIn(-4, { cellWidth: 8, rowHeight: 18 }) == 0;
	}
}
