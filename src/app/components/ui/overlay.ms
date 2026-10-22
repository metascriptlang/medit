import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor } from "../../../../../neon/src/core/signal";
import { View } from "../../../../../neon/src/components/primitives";

// Parked: `color` leaves Box once ~/metascript/.inbox/compiler/2026-10-21-setter-updater-of-a-32-byte-struct-fails-in-clang.md
// is fixed; four float64 fields alone fail `createSignal<Box>` in clang.
export struct Box {
	x: float64;
	y: float64;
	width: float64;
	height: float64;
	color: string;
}

export const NO_BOX: Box = { x: 0, y: 0, width: 0, height: 0, color: "" };

export function Overlay(props: {
	box: Accessor<Box>;
	shown?: Accessor<boolean> | null;
}): NeonNode {
	const shown = props.shown;
	return <View
		style={{
			position: "absolute",
			left: props.box().x,
			top: props.box().y,
			width: props.box().width,
			height: props.box().height,
			backgroundColor: props.box().color,
			opacity: shown === null || shown() ? 1 : 0,
			pointerEvents: "none",
		}}
	/>;
}

when (testBuild) {
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { HostNode, mockHost, mockNode, render } from "../../../../../neon/src/render/host";
	import { Style } from "../../../../../neon/src/render/style";

	test "an overlay sits at its box in its colour and hides without leaving its place" {
		const [box, setBox] = createSignal<Box>({ x: 1, y: 2, width: 3, height: 4, color: "#123" });
		const [on, setOn] = createSignal<boolean>(true);
		const root = mockNode("root");
		render(<Overlay box={box()} shown={on()} />, mockHost(), root as unknown as HostNode);
		flush();
		const style = (): Style => root.children[0].style as Style;
		assert style().left == 1 && style().top == 2 && style().width == 3 && style().backgroundColor == "#123" && style().opacity == 1;
		setOn(false);
		setBox({ x: 5, y: 2, width: 3, height: 4, color: "#123" });
		flush();
		assert style().opacity == 0 && style().left == 5;
	}
}
