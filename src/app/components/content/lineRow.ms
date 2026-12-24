import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Accessor } from "../../../../../neon/src/core/signal";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import { styleToCss } from "../../../../../neon/src/render/css";
import { Text } from "../../../../../neon/src/components/primitives";
import { useLook } from "../../theme";
import { useGrid } from "../ui/grid";

export struct Row {
	spans: TextSpan[];
}

function sameStyle(a: Style | null, b: Style | null): boolean {
	if (a === b) { return true; }
	if (a === null || b === null) { return false; }
	return styleToCss(a as Style) == styleToCss(b as Style);
}

// Whether two rows draw the same: the same texts in the same styles with the same press handlers.
export function sameRow(a: Row, b: Row): boolean {
	if (a.spans.length != b.spans.length) { return false; }
	for (let i = 0; i < a.spans.length; i++) {
		const x = a.spans[i];
		const y = b.spans[i];
		if (x.text != y.text || x.onPress !== y.onPress || !sameStyle(x.style, y.style)) { return false; }
	}
	return true;
}

export function LineRow(props: {
	row: Accessor<Row>;
	onPress?: ((e: NeonEvent) => void) | null;
}): NeonNode {
	const grid = useGrid();
	const look = useLook();
	return <Text
		style={{ fontSize: look.fontSize, fontFamily: look.fontFamily, height: grid().rowHeight, top: grid().textTop }}
		cellWidth={grid().cellWidth}
		spans={props.row().spans}
		onPress={props.onPress}
	/>;
}

when (testBuild) {
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../neon/src/render/event";
	import { HostNode, MockNode, fireEventWith, mockHost, mockNode, mockToString, render } from "../../../../../neon/src/render/host";
	import { Grid, GridContext } from "../ui/grid";

	test "rows with the same texts and styles are the same, whatever objects carry them" {
		const a: Row = { spans: [{ text: "let", style: { color: "#fff", textDecorationLine: "underline" } }, { text: " x" }] };
		const b: Row = { spans: [{ text: "let", style: { color: "#fff", textDecorationLine: "underline" } }, { text: " x" }] };
		assert sameRow(a, b);
		assert !sameRow(a, { spans: [{ text: "let", style: { color: "#fff" } }, { text: " x" }] });
		assert !sameRow(a, { spans: [{ text: "let", style: { color: "#fff", textDecorationLine: "underline" } }, { text: " y" }] });
		assert !sameRow(a, { spans: [{ text: "let", style: { color: "#fff", textDecorationLine: "underline" } }] });
		const press = (e: NeonEvent): void => {};
		assert !sameRow({ spans: [{ text: "a", onPress: press }] }, { spans: [{ text: "a" }] });
		assert sameRow({ spans: [{ text: "a", onPress: press }] }, { spans: [{ text: "a", onPress: press }] });
	}

	test "a row shows its spans in the grid's cells and reports a press" {
		const [grid, _setGrid] = createSignal<Grid>({ cellWidth: 8, rowHeight: 18 });
		const [row, setRow] = createSignal<Row>({ spans: [{ text: "hello" }, { text: " world" }] });
		let pressed = 0;
		const root = mockNode("root");
		render(<GridContext value={{ grid }}>
			<LineRow row={row()} onPress={(e: NeonEvent): void => { pressed += 1; }} />
		</GridContext>, mockHost(), root as unknown as HostNode);
		flush();
		assert mockToString(root) == "<root><text cellWidth=\"8\"><text>hello</text><text> world</text></text></root>";
		fireEventWith(root.children[0] as MockNode, "onPress", neonEvent("press"));
		flush();
		assert pressed == 1;
		setRow({ spans: [{ text: "changed" }] });
		flush();
		assert mockToString(root) == "<root><text cellWidth=\"8\"><text>changed</text></text></root>";
	}
}
