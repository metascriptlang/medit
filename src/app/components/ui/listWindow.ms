import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Accessor, accessor, createSignal } from "../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../neon/src/core/memo";
import { Repeat } from "../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../neon/src/components/primitives";
import { scrolledTop } from "../../../view/cells";
import { useLook } from "../../theme";
import { Box, NO_BOX, Overlay } from "./overlay";
import { columnsIn, useGrid } from "./grid";
import { LineRow, Row, sameRow } from "../content/lineRow";

const EMPTY: Row = { spans: [] };

// The rows of a list seen through a window of `capacity` rows that follows the selected row, and
// `keepFrom` with it when both fit, or starts at `top` when the caller places it. A row is built
// only while it is in the window, and rebuilt only when what it reads changes.
export function ListWindow(props: {
	count: Accessor<int32>;
	capacity: Accessor<int32>;
	selected: Accessor<int32>;
	row: (index: int32, columns: int32) => Row;
	keepFrom?: Accessor<int32> | null;
	top?: Accessor<int32> | null;
	columns?: Accessor<int32> | null;
	inset?: Accessor<int32> | null;
	onPress?: ((index: int32) => void) | null;
}): NeonNode {
	const grid = useGrid();
	const look = useLook();
	const [width, setWidth] = createSignal<float64>(0);
	const given = props.columns;
	const insetOf = props.inset;
	const inset = (): int32 => insetOf === null ? 0 : (insetOf as Accessor<int32>)();
	const columns = createMemo<int32>((): int32 => given === null
		? columnsIn(width() - 2 * inset() * grid().cellWidth, grid())
		: (given as Accessor<int32>)());
	const keep = props.keepFrom;
	const placed = props.top;
	const top = placed !== null ? placed as Accessor<int32> : createMemo<int32>((prev: int32 | null): int32 => {
		const cap = props.capacity();
		const count = props.count();
		const kept = keep === null ? -1 : (keep as Accessor<int32>)();
		const last = prev === null ? 0 : prev as int32;
		const anchored = kept < 0 ? last : scrolledTop(last, kept, cap, count);
		return scrolledTop(anchored, Math.max(0, props.selected()), cap, count);
	});
	const visible = createMemo<number>((): number => Math.max(0, Math.min(props.capacity(), props.count() - top())));
	const picked = createMemo<Box>((): Box => {
		const sel = props.selected();
		if (sel < 0 || sel >= props.count()) { return NO_BOX; }
		const g = grid();
		return { x: 0, y: (sel - top()) * g.rowHeight, width: (columns() + 2 * inset()) * g.cellWidth, height: g.rowHeight };
	});
	const press = props.onPress;
	const slot = (index: number): NeonNode => {
		const k = index as int32;
		const row = createMemo<Row>((): Row => k < props.count() ? props.row(k, columns()) : EMPTY, { equals: sameRow });
		const pressed = press === null ? null : (e: NeonEvent): void => { (press as (index: int32) => void)(k); };
		return <LineRow row={row()} onPress={pressed} />;
	};
	return <View
		style={{
			height: props.capacity() * grid().rowHeight,
			paddingLeft: inset() * grid().cellWidth,
			overflow: "hidden",
		}}
		onLayout={given === null ? (e: NeonEvent): void => { setWidth(e.width); } : null}
	>
		<Overlay box={picked()} color={look.selection} shown={picked().width > 0} />
		{Repeat({ count: visible, from: accessor((): number => top()), children: slot })}
	</View>;
}

when (testBuild) {
	import { flush } from "../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../neon/src/render/host";
	import { Style } from "../../../../../neon/src/render/style";
	import { deliveryCountingHost, mounted, mountedOn, textsIn } from "./testing";

	function numbered(k: int32, columns: int32): Row {
		return { spans: [{ text: `row ${k}`.padEnd(columns, " ") }] };
	}

	test "a window shows the rows around the selection and reports a press by its row" {
		const [selected, setSelected] = createSignal<int32>(0);
		let pressed = -1;
		const root = mounted(<ListWindow
			count={30}
			capacity={5}
			selected={selected()}
			columns={8}
			row={numbered}
			onPress={(k: int32): void => { pressed = k; }}
		/>);
		assert textsIn(root).join("|") == "row 0   |row 1   |row 2   |row 3   |row 4   ";
		setSelected(7);
		flush();
		assert textsIn(root).join("|") == "row 3   |row 4   |row 5   |row 6   |row 7   ";
		const list = root.children[0] as MockNode;
		const shade = list.children[0].style as Style;
		assert shade.top == 4 * 20 && shade.width == 80 && shade.opacity == 1;
		fireEventWith(list.children[2] as MockNode, "onPress", neonEvent("press"));
		assert pressed == 4;
	}

	test "a kept row stays in view above the selection when both fit" {
		const [selected, setSelected] = createSignal<int32>(0);
		const [kept, setKept] = createSignal<int32>(-1);
		const root = mounted(<ListWindow count={30} capacity={4} selected={selected()} keepFrom={kept()} columns={6} row={numbered} />);
		setSelected(9);
		flush();
		assert textsIn(root)[0] == "row 6 ";
		setKept(5);
		setSelected(7);
		flush();
		assert textsIn(root)[0] == "row 5 ";
	}

	test "a window placed by its caller starts where it is told" {
		const [top, setTop] = createSignal<int32>(4);
		const root = mounted(<ListWindow count={30} capacity={2} selected={5} top={top()} columns={6} row={numbered} />);
		assert textsIn(root).join("|") == "row 4 |row 5 ";
		setTop(5);
		flush();
		assert textsIn(root).join("|") == "row 5 |row 6 ";
	}

	test "a list without a selection shows no shade and its width gives the columns" {
		const root = mounted(<ListWindow count={2} capacity={4} selected={-1} inset={1} row={numbered} />);
		const list = root.children[0] as MockNode;
		assert list.children[0].style !== null && (list.children[0].style as Style).opacity == 0;
		const layout: NeonEvent = { ...neonEvent("layout"), width: 100 };
		fireEventWith(list, "onLayout", layout);
		flush();
		assert textsIn(root).join("|") == "row 0   |row 1   ";
	}

	test "moving the selection inside the window rebuilds no row, and a scroll builds only the row it shows" {
		const counter: int32[] = [0];
		const [selected, setSelected] = createSignal<int32>(0);
		const _root = mountedOn(deliveryCountingHost(counter), <ListWindow count={30} capacity={5} selected={selected()} columns={8} row={numbered} />);
		assert counter[0] == 5;
		setSelected(3);
		flush();
		assert counter[0] == 5;
		setSelected(5);
		flush();
		assert counter[0] == 6;
	}
}
