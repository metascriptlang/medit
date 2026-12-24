import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { Outcome, defaultKeymap } from "../../../../input/keymap";
import { workspaceCommands } from "../../../../commands/workspaceCommands";
import { cellsOf } from "../../../../view/cells";
import { CARET, MUTED } from "../../../theme";
import { useWorkspace } from "../../../services/workspace";
import { LineRow } from "../../content/lineRow";
import { useGrid } from "../../ui/grid";

const HINT = "ctrl+p opens a file · ctrl+shift+t reopens the last one closed";

// What shows while no tab is open: how to open one, the last message told since, and the keys of
// the workspace commands, which need no editor.
export function EmptyState(props: {
	notice: Accessor<string>;
	focusAsked: Accessor<int32>;
}): NeonNode {
	const workspace = useWorkspace();
	const keymap = defaultKeymap();
	const commands = workspaceCommands();
	const grid = useGrid();
	const [told, setTold] = createSignal<string>("");
	let area: ViewHandle | null = null;
	createEffect<string>(
		(prev: string | null): string => props.notice(),
		(message: string, prev: string | null): Cleanup | null => {
			if (prev !== null) { setTold(message); }
			return null;
		},
	);
	createEffect<int32>(
		(prev: int32 | null): int32 => props.focusAsked(),
		(n: int32, prev: int32 | null): Cleanup | null => {
			if (prev !== null && area !== null) { (area as ViewHandle).focus(); }
			return null;
		},
	);
	const key = (e: NeonEvent): void => {
		const r = keymap.feed({ key: e.key, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey });
		if (r.outcome != Outcome.Run) { return; }
		const run = commands.get(r.command);
		if (run !== undefined) { run(workspace); }
	};
	return <View
		style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, justifyContent: "center", alignItems: "center" }}
		focusable
		ref={(handle: ViewHandle): void => {
			area = handle;
			onSettled((): Cleanup | null => {
				handle.focus();
				return (): void => { area = null; };
			});
		}}
		onKeyDown={key}
	>
		<View style={{ width: cellsOf(HINT) * grid().cellWidth, maxWidth: "100%" }}>
			<LineRow row={{ spans: [{ text: HINT, style: { color: MUTED } }] }} />
		</View>
		<Show when={told().byteLength > 0}>
			<View style={{ width: cellsOf(told()) * grid().cellWidth, maxWidth: "100%" }}>
				<LineRow row={{ spans: [{ text: told(), style: { color: CARET } }] }} />
			</View>
		</Show>
	</View>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { Host, HostNode, MockNode, fireEventWith, mockHost } from "../../../../../../neon/src/render/host";
	import { Workspace, noWorkspace } from "../../../../model/workspace/workspace";
	import { WorkspaceContext } from "../../../services/workspace";
	import { mountedOn, textsIn } from "../../ui/testing";

	function press(key: string, ctrl: boolean, shift: boolean): NeonEvent {
		return { ...neonEvent("keydown"), key, ctrlKey: ctrl, shiftKey: shift };
	}

	test "the empty state runs the workspace commands its keys name, shows what is told after it mounts and takes the focus" {
		const calls: string[] = [];
		const workspace: Workspace = {
			...noWorkspace(),
			quickOpen: (): void => { calls.push("quickOpen"); },
			reopenClosed: (): void => { calls.push("reopenClosed"); },
			projectSearch: (): void => { calls.push("projectSearch"); },
			projectDiagnostics: (): void => { calls.push("projectDiagnostics"); },
			activateTab: (index: int32): void => { calls.push(`activateTab ${index}`); },
		};
		const [notice, setNotice] = createSignal<string>("before", { equals: false });
		const [asked, ask] = createSignal<int32>(0);
		let focused = 0;
		const host: Host = { ...mockHost(), focus: (node: HostNode, on: boolean): void => { if (on) { focused += 1; } } };
		const root = mountedOn(host, <WorkspaceContext value={workspace}>
			<EmptyState notice={notice()} focusAsked={asked()} />
		</WorkspaceContext>);
		assert focused == 1 && textsIn(root).join("|") == HINT;
		const area = root.children[0] as MockNode;
		for (const [k, ctrl, shift] of [["p", true, false], ["e", true, false], ["T", true, true], ["F", true, true], ["M", true, true], ["2", false, false], ["x", true, false]] as Array<[string, boolean, boolean]>) {
			fireEventWith(area, "onKeyDown", press(k, ctrl, shift));
		}
		assert calls.join(",") == "quickOpen,quickOpen,reopenClosed,projectSearch,projectDiagnostics";
		setNotice("cannot read a.ms");
		flush();
		assert textsIn(root).join("|") == `${HINT}|cannot read a.ms`;
		ask(1);
		flush();
		assert focused == 2;
	}
}
