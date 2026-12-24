import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { View } from "../../../../../../neon/src/components/primitives";
import { PADDING, PANEL } from "../../../theme";
import { Box } from "../../ui/overlay";
import { PICKER_ROWS, pickerBox } from "../../ui/picker";
import { useGrid } from "../../ui/grid";
import { ListWindow } from "../../ui/listWindow";
import { Row } from "../../content/lineRow";
import { fileRow, switcherColumns } from "../quickOpen/quickOpenPicker";

// The tabs ctrl+tab steps through, as wide as the longest path, with the selected one marked.
export function TabSwitcher(props: {
	paths: Accessor<string[]>;
	selected: Accessor<int32>;
	width: Accessor<float64>;
}): NeonNode {
	const grid = useGrid();
	const columns = createMemo<int32>((): int32 => switcherColumns(props.paths()));
	const rows = createMemo<int32>((): int32 => Math.min(PICKER_ROWS, props.paths().length as int32));
	const box = createMemo<Box>((): Box => {
		const g = grid();
		return pickerBox(columns(), props.paths().length as int32, PICKER_ROWS, g.rowHeight, props.width(), g.cellWidth, g.rowHeight, PADDING);
	});
	return <View
		style={{
			position: "absolute",
			left: box().x,
			top: box().y,
			width: box().width,
			padding: PADDING,
			backgroundColor: PANEL,
		}}>
		<ListWindow
			count={rows()}
			capacity={rows()}
			selected={props.selected()}
			columns={columns()}
			row={(k: int32, width: int32): Row => fileRow(props.paths()[k], [], width)}
		/>
	</View>;
}

when (testBuild) {
	import { createSignal } from "../../../../../../neon/src/core/signal";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { MockNode } from "../../../../../../neon/src/render/host";
	import { Style } from "../../../../../../neon/src/render/style";
	import { mounted, textsIn } from "../../ui/testing";

	test "the switcher lists the recent tabs' paths centred, and follows the selection" {
		const [selected, setSelected] = createSignal<int32>(1);
		const root = mounted(<TabSwitcher paths={["src/b.ms", "a.ms"]} selected={selected()} width={1000} />);
		const texts = textsIn(root);
		assert texts.length == 2 && texts[0].startsWith("b.ms src") && texts[1].startsWith("a.ms ");
		const box = root.children[0] as MockNode;
		assert (box.style as Style).width == 30 * 10 + 2 * PADDING && (box.style as Style).left == (1000 - (30 * 10 + 2 * PADDING)) / 2;
		const list = box.children[0] as MockNode;
		assert (list.children[0].style as Style).top == 20;
		setSelected(0);
		flush();
		assert (list.children[0].style as Style).top == 0;
	}
}
