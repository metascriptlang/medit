import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor, accessor } from "../../../../../neon/src/core/signal";
import { Box } from "./overlay";
import { POPUP_INSET, Popup } from "./popup";
import { ListWindow } from "./listWindow";
import { Row } from "../content/lineRow";

export function PopupList(props: {
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	capacity: Accessor<int32>;
	count: Accessor<int32>;
	selected: Accessor<int32>;
	columns: Accessor<int32>;
	row: (index: int32, columns: int32) => Row;
	top?: Accessor<int32> | null;
}): NeonNode {
	const list = ListWindow({
		count: props.count,
		capacity: props.capacity,
		selected: props.selected,
		columns: props.columns,
		inset: accessor((): int32 => POPUP_INSET),
		top: props.top,
		row: props.row,
	});
	return <Popup shown={props.shown()} box={props.box()}>{list}</Popup>;
}

when (testBuild) {
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { Style } from "../../../../../neon/src/render/style";
	import { mounted, textsIn } from "./testing";

	test "a popup list shows a window of its rows inside its inset with the selection shaded" {
		const [selected, setSelected] = createSignal<int32>(0);
		const root = mounted(<PopupList
			shown={true}
			box={{ x: 0, y: 0, width: 82, height: 62, color: "" }}
			capacity={3}
			count={10}
			selected={selected()}
			columns={6}
			row={(k: int32, columns: int32): Row => ({ spans: [{ text: `item ${k}`.padEnd(columns, " ") }] })}
		/>);
		assert textsIn(root).join("|") == "item 0|item 1|item 2";
		const list = root.children[0].children[0];
		assert (list.style as Style).paddingLeft == 10 && (list.children[0].style as Style).width == 80;
		setSelected(5);
		flush();
		assert textsIn(root).join("|") == "item 3|item 4|item 5";
	}
}
