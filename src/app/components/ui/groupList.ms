import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor } from "../../../../../neon/src/core/signal";
import { Groups } from "../../../model/lists/groupedRows";
import { ListWindow } from "./listWindow";
import { Row } from "../content/lineRow";

// Items under their groups' header rows, the selected item in view with its header when it is the
// first of its group. A press on a header picks the group's first item.
export function GroupList<T>(props: {
	groups: Accessor<Groups<T>>;
	selected: Accessor<int32>;
	capacity: Accessor<int32>;
	header: (key: string, count: int32, columns: int32) => Row;
	item: (item: T, columns: int32) => Row;
	onPick: (k: int32) => void;
}): NeonNode {
	const row = (index: int32, columns: int32): Row => {
		const g = props.groups();
		const at = g.rowAt(index);
		return at.item < 0
			? props.header(g.keys[at.group], g.items[at.group].length as int32, columns)
			: props.item(g.items[at.group][at.item], columns);
	};
	const selectedRow = (): int32 => {
		const k = props.selected();
		return k < 0 || k >= props.groups().count ? -1 : props.groups().rowOf(k);
	};
	const keepFrom = (): int32 => {
		const at = selectedRow();
		return at > 0 && props.groups().rowAt(at - 1).item < 0 ? at - 1 : -1;
	};
	const pick = (index: int32): void => {
		const k = props.groups().itemOfRow(index);
		if (k >= 0) { props.onPick(k); }
	};
	return <ListWindow
		count={props.groups().rowCount()}
		capacity={props.capacity()}
		selected={selectedRow()}
		keepFrom={keepFrom()}
		row={row}
		onPress={pick}
	/>;
}

when (testBuild) {
	import { accessor, createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { NeonEvent, neonEvent } from "../../../../../neon/src/render/event";
	import { fireEventWith } from "../../../../../neon/src/render/host";
	import { mounted, textsIn } from "./testing";
	import { DEFAULT_LOOK } from "../../theme";
	import { fitted, headerRow } from "../content/rowSpans";

	test "a group list shows each header above its items and picks the first item from a header" {
		const groups = new Groups<string>(["a.ms", "b.ms"], [["one", "two"], ["three"]]);
		const [selected, setSelected] = createSignal<int32>(0);
		let picked = -1;
		const root = mounted(GroupList<string>({
			groups: accessor((): Groups<string> => groups),
			selected,
			capacity: accessor((): int32 => 3),
			header: (key: string, count: int32, columns: int32): Row => headerRow(DEFAULT_LOOK, key, count, columns),
			item: (item: string, columns: int32): Row => fitted([{ text: `  ${item}`, style: {} }], columns),
			onPick: (k: int32): void => { picked = k; },
		}));
		const list = root.children[0];
		const layout: NeonEvent = { ...neonEvent("layout"), width: 80 };
		fireEventWith(list, "onLayout", layout);
		flush();
		assert textsIn(root).join("|") == "a.ms  2 |  one   |  two   ";
		setSelected(2);
		flush();
		assert textsIn(root).join("|") == "  two   |b.ms  1 |  three ";
		fireEventWith(list.children[2], "onPress", neonEvent("press"));
		assert picked == 2;
	}
}
