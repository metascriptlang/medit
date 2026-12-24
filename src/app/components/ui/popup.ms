import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor } from "../../../../../neon/src/core/signal";
import { Show } from "../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../neon/src/components/primitives";
import { useLook } from "../../theme";
import { Box } from "./overlay";

export const POPUP_BORDER: float64 = 1;
export const POPUP_INSET: int32 = 1;

// The size of a popup showing `rows` rows of `columns` cells inside its inset and border.
export function popupSize(columns: int32, rows: int32, cellWidth: float64, rowHeight: float64): [float64, float64] {
	return [(columns + 2 * POPUP_INSET) * cellWidth + 2 * POPUP_BORDER, rows * rowHeight + 2 * POPUP_BORDER];
}

export struct Placement {
	box: Box;
	rows: int32;
	above: boolean;
}

// Below the row the anchor is on, its text lined up with the anchor, unless the popup does not fit
// there and there is more room above; then as many rows as the side it is on has room for.
export function menuPlaced(
	columns: int32, wanted: int32, x: float64, row: int32, viewRows: int32,
	rowHeight: float64, cellWidth: float64, areaWidth: float64,
): Placement {
	const below = viewRows - row - 1;
	const above = wanted > below && row > below;
	const rows = Math.max(1, Math.min(wanted, above ? row : below));
	const [width, height] = popupSize(columns, rows, cellWidth, rowHeight);
	return {
		box: {
			x: Math.max(0, Math.min(x - POPUP_INSET * cellWidth - POPUP_BORDER, areaWidth - width)),
			y: above ? row * rowHeight - height : (row + 1) * rowHeight,
			width,
			height,
		},
		rows,
		above,
	};
}

// A bordered box over the editor at `box`, which presses pass through.
export function Popup(props: {
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	children: NeonNode;
}): NeonNode {
	const look = useLook();
	return <Show when={props.shown()}>
		<View
			style={{
				position: "absolute",
				left: props.box().x,
				top: props.box().y,
				width: props.box().width,
				height: props.box().height,
				backgroundColor: look.panel,
				borderColor: look.field,
				borderWidth: POPUP_BORDER,
				overflow: "hidden",
				pointerEvents: "none",
			}}>
			{props.children}
		</View>
	</Show>;
}

when (testBuild) {
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { Style } from "../../../../../neon/src/render/style";
	import { Text } from "../../../../../neon/src/components/primitives";
	import { PANEL } from "../../theme";
	import { mounted, textsIn } from "./testing";

	test "a popup goes below its row unless below is short and above is not, and stays in the area" {
		const down = menuPlaced(10, 12, 50, 2, 30, 20, 10, 1000);
		assert !down.above && down.rows == 12 && down.box.y == 60 && down.box.x == 39 && down.box.width == 122;
		const up = menuPlaced(10, 12, 50, 25, 30, 20, 10, 1000);
		assert up.above && up.rows == 12 && up.box.y == 500 - 242;
		const squeezed = menuPlaced(10, 12, 995, 3, 9, 20, 10, 1000);
		assert !squeezed.above && squeezed.rows == 5 && squeezed.box.x == 1000 - 122;
	}

	test "a popup shows its content at its box while shown" {
		const [shown, setShown] = createSignal<boolean>(true);
		const root = mounted(<Popup shown={shown()} box={{ x: 3, y: 4, width: 50, height: 22 }}><Text>card</Text></Popup>);
		const style = root.children[0].style as Style;
		assert textsIn(root).join("|") == "card" && style.left == 3 && style.top == 4 && style.height == 22 && style.backgroundColor == PANEL;
		setShown(false);
		flush();
		assert textsIn(root).length == 0;
	}
}
