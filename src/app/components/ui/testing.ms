import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { Host, HostNode, MockNode, mockHost, mockNode, render } from "../../../../../neon/src/render/host";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { spanParagraph } from "../../../../../neon/src/render/spanHost";
import { Grid, GridContext } from "./grid";

export const TEST_GRID: Grid = { cellWidth: 10, rowHeight: 20 };

export function mountedOn(host: Host, view: NeonNode): MockNode {
	const [grid, _setGrid] = createSignal<Grid>(TEST_GRID);
	const root = mockNode("root");
	render(<GridContext value={{ grid }}>{view}</GridContext>, host, root as unknown as HostNode);
	flush();
	return root;
}

export function mounted(view: NeonNode): MockNode {
	return mountedOn(mockHost(), view);
}

// A mock host that draws a Text as one paragraph and counts the spans it is handed: one per Text
// at mount, then one per Text whose spans changed.
export function deliveryCountingHost(counter: int32[]): Host {
	return {
		...mockHost(),
		paragraph: (host: Host, node: HostNode, before: HostNode | null, kids: NeonNode | null, spans: Accessor<TextSpan[]> | null): void => {
			spanParagraph((n: HostNode, delivered: TextSpan[]): void => { counter[0] = counter[0] + 1; }, node, kids, spans);
		},
	};
}

export function textsIn(node: MockNode): string[] {
	const out: string[] = [];
	const flat = (n: MockNode): string => {
		let line = n.text;
		for (const c of n.children) { line += flat(c); }
		return line;
	};
	const walk = (n: MockNode): void => {
		if (n.tag == "text") {
			out.push(flat(n));
			return;
		}
		for (const c of n.children) { walk(c); }
	};
	walk(node);
	return out;
}
