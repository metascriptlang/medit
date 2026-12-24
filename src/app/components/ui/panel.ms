import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Accessor } from "../../../../../neon/src/core/signal";
import { Show } from "../../../../../neon/src/macros/ui/flow";
import { View, ViewHandle } from "../../../../../neon/src/components/primitives";
import { PADDING, PANEL } from "../../theme";
import { focusWhenShown } from "./focus";

// A panel docked under the editors. Given `onKeyDown`, it takes the keys itself and the focus each
// time it is shown; without it, a field inside does.
export function Panel(props: {
	shown: Accessor<boolean>;
	onKeyDown?: ((e: NeonEvent) => void) | null;
	children: NeonNode;
}): NeonNode {
	const keys = props.onKeyDown;
	const takesKeys = keys !== null;
	return <Show when={props.shown()}>
		<View
			style={{ padding: PADDING, backgroundColor: PANEL }}
			focusable={takesKeys}
			ref={takesKeys ? (handle: ViewHandle): void => { focusWhenShown(props.shown, (): void => { handle.focus(); }); } : null}
			onKeyDown={keys}
		>
			{props.children}
		</View>
	</Show>;
}

when (testBuild) {
	import { createSignal } from "../../../../../neon/src/core/signal";
	import { flush } from "../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../neon/src/render/event";
	import { Host, HostNode, fireEventWith, mockHost } from "../../../../../neon/src/render/host";
	import { Text } from "../../../../../neon/src/components/primitives";
	import { mountedOn, textsIn } from "./testing";

	test "a panel shows its content while shown, takes the keys, and takes the focus each time it is opened" {
		const [shown, setShown] = createSignal<boolean>(true, { equals: false });
		let focused = 0;
		let keys = 0;
		const h = mockHost();
		const host: Host = { ...h, focus: (node: HostNode, on: boolean): void => { if (on) { focused += 1; } } };
		const root = mountedOn(host, <Panel shown={shown()} onKeyDown={(e: NeonEvent): void => { keys += 1; }}>
			<Text>inside</Text>
		</Panel>);
		assert textsIn(root).join("|") == "inside" && focused == 1;
		fireEventWith(root.children[0], "onKeyDown", neonEvent("keydown"));
		assert keys == 1;
		setShown(true);
		flush();
		assert focused == 2;
		setShown(false);
		flush();
		assert textsIn(root).length == 0;
	}
}
