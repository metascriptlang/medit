import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { createEffect } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { Show } from "../../../../../neon/src/macros/ui/flow";
import { TextInputHandle, View } from "../../../../../neon/src/components/primitives";
import { MenuMove } from "../../../model/lists/menu";
import { ListKey, listKeyOf, moveOf } from "../../../input/listKeys";
import { keyPress, useKeys } from "../../keys";
import { GAP, useLook } from "../../theme";
import { Backdrop, keepFocus } from "./backdrop";
import { Field } from "./field";
import { focusWhenShown } from "./focus";
import { Box } from "./overlay";
import { useGrid } from "./grid";
import { ListWindow } from "./listWindow";
import { Row } from "../content/lineRow";

export const PICKER_ROWS: int32 = 16;

// A picker's box, centred in `areaWidth` at `y`: `columns` cells wide inside its padding, and as
// tall as `count` rows up to `capacity`.
export function pickerBox(columns: int32, count: int32, capacity: int32, y: float64, areaWidth: float64, cellWidth: float64, rowHeight: float64, padding: float64): Box {
	const width = Math.min(areaWidth, columns * cellWidth + 2 * padding);
	return { x: (areaWidth - width) / 2, y, width, height: Math.min(count, capacity) * rowHeight };
}

// A field over a window of rows. It holds the text typed while it is shown and starts empty each
// time; `box` gives its place, its list's height and its width with the padding.
export function Picker(props: {
	placeholder: string;
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	count: Accessor<int32>;
	selected: Accessor<int32>;
	row: (index: int32, columns: int32) => Row;
	onQuery: (text: string) => void;
	onMove: (m: MenuMove) => void;
	onConfirm: () => void;
	onCancel: () => void;
}): NeonNode {
	const grid = useGrid();
	const look = useLook();
	const keys = useKeys();
	const [query, setQuery] = createSignal<string>("");
	createEffect<boolean>(
		(prev: boolean | null): boolean => props.shown(),
		(on: boolean, prev: boolean | null): Cleanup | null => {
			if (!on) { setQuery(""); }
			return null;
		},
	);
	const capacity = (): int32 => grid().rowHeight <= 0 ? 0 : Math.round(props.box().height / grid().rowHeight) as int32;
	const columns = (): int32 => grid().cellWidth <= 0 ? 0 : Math.round((props.box().width - 2 * look.padding) / grid().cellWidth) as int32;
	const key = (e: NeonEvent): void => {
		const k = listKeyOf(keyPress(e, keys).key);
		if (k === null) { return; }
		e.stopPropagation();
		match (k as ListKey) {
			ListKey.Confirm => {
				setQuery("");
				props.onConfirm();
			}
			ListKey.Cancel => { props.onCancel(); }
			_ => { props.onMove(moveOf(k as ListKey) as MenuMove); }
		}
	};
	return <Show when={props.shown()}>
		<View
			style={{
				position: "absolute",
				left: props.box().x,
				top: props.box().y,
				width: props.box().width,
				padding: look.padding,
				backgroundColor: look.panel,
			}}>
			<Backdrop />
			<Field
				value={query()}
				placeholder={props.placeholder}
				ref={(input: TextInputHandle): void => { focusWhenShown(props.shown, (): void => { input.focus(); }); }}
				onChangeText={(text: string): void => {
					setQuery(text);
					props.onQuery(text);
				}}
				onKeyDown={key}
			/>
			<View style={{ marginTop: GAP }} onPointerDown={keepFocus}>
				<ListWindow count={props.count()} capacity={capacity()} selected={props.selected()} columns={columns()} row={props.row} />
			</View>
		</View>
	</Show>;
}

when (testBuild) {
	import { flush } from "../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../neon/src/render/event";
	import { Host, HostNode, MockNode, fireEventWith, mockHost } from "../../../../../neon/src/render/host";
	import { KeyPlatform } from "../../../input/keymap";
	import { KeysContext } from "../../keys";
	import { mounted, mountedOn, textsIn } from "./testing";

	function keyDown(key: string): NeonEvent {
		return { ...neonEvent("keydown"), key };
	}

	function valueOf(field: MockNode): string {
		for (const a of field.attrs) {
			if (a.name == "value" && a.value !== null) { return a.value as string; }
		}
		return "";
	}

	test "a picker is placed by its box, centred, its list as tall as its rows" {
		const b = pickerBox(20, 30, 16, 18, 400, 10, 20, 6);
		assert b.width == 212 && b.x == 94 && b.y == 18 && b.height == 320;
		const narrow = pickerBox(20, 3, 16, 18, 100, 10, 20, 6);
		assert narrow.x == 0 && narrow.width == 100 && narrow.height == 60;
	}

	test "a picker lists its rows, routes its keys, reports its text and starts empty when shown again" {
		const [shown, setShown] = createSignal<boolean>(true);
		const [selected, setSelected] = createSignal<int32>(0);
		const moves: MenuMove[] = [];
		const texts: string[] = [];
		let confirmed = 0;
		let cancelled = 0;
		let focused = 0;
		const host: Host = { ...mockHost(), focus: (node: HostNode, on: boolean): void => { if (on) { focused += 1; } } };
		const root = mountedOn(host, <Picker
			placeholder="file"
			shown={shown()}
			box={pickerBox(8, 5, 3, 0, 400, 10, 20, 6)}
			count={5}
			selected={selected()}
			row={(k: int32, columns: int32): Row => ({ spans: [{ text: `file ${k}`.padEnd(columns, " ") }] })}
			onQuery={(text: string): void => { texts.push(text); }}
			onMove={(m: MenuMove): void => { moves.push(m); }}
			onConfirm={(): void => { confirmed += 1; }}
			onCancel={(): void => { cancelled += 1; }}
		/>);
		assert focused == 1;
		assert textsIn(root).join("|") == "file 0  |file 1  |file 2  ";
		setSelected(4);
		flush();
		assert textsIn(root).join("|") == "file 2  |file 3  |file 4  ";
		const field = root.children[0].children[1];
		for (const k of ["ArrowDown", "ArrowUp", "PageUp", "PageDown", "Enter", "Escape", "x"]) {
			fireEventWith(field, "onKeyDown", keyDown(k));
		}
		assert moves.length == 4 && moves[0] == MenuMove.Next && moves[1] == MenuMove.Previous && moves[2] == MenuMove.First && moves[3] == MenuMove.Last;
		assert confirmed == 1 && cancelled == 1;
		const typed: NeonEvent = { ...neonEvent("change"), value: "ab" };
		fireEventWith(field, "onChangeText", typed);
		flush();
		assert texts.length == 1 && texts[0] == "ab" && valueOf(field) == "ab";
		setShown(false);
		flush();
		setShown(true);
		flush();
		assert focused == 2 && texts.length == 1 && valueOf(root.children[0].children[1]) == "";
	}

	test "on a Mac control+n and control+p step through a picker's rows as the arrows do" {
		const moves: MenuMove[] = [];
		const root = mounted(<KeysContext value={KeyPlatform.Apple}><Picker
			placeholder="file"
			shown={true}
			box={pickerBox(8, 5, 3, 0, 400, 10, 20, 6)}
			count={5}
			selected={0}
			row={(k: int32, columns: int32): Row => ({ spans: [{ text: `file ${k}` }] })}
			onQuery={(text: string): void => {}}
			onMove={(m: MenuMove): void => { moves.push(m); }}
			onConfirm={(): void => {}}
			onCancel={(): void => {}}
		/></KeysContext>);
		for (const k of ["n", "p", "x"]) {
			const held: NeonEvent = { ...keyDown(k), ctrlKey: true };
			fireEventWith(root.children[0].children[1], "onKeyDown", held);
		}
		assert moves.length == 2 && moves[0] == MenuMove.Next && moves[1] == MenuMove.Previous;
	}
}
