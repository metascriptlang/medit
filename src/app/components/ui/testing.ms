import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { Host, HostNode, MockNode, mockHost, mockNode, render } from "../../../../../neon/src/render/host";
import { Style, StyleValue } from "../../../../../neon/src/render/style";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { spanParagraph } from "../../../../../neon/src/render/spanHost";
import { KeyPlatform } from "../../../input/keymap";
import { KeysContext } from "../../keys";
import { Grid, GridContext } from "./grid";

export const TEST_GRID: Grid = { cellWidth: 10, rowHeight: 20 };

export function mountedOn(host: Host, view: NeonNode): MockNode {
	const [grid, _setGrid] = createSignal<Grid>(TEST_GRID);
	const root = mockNode("root");
	render(<KeysContext value={KeyPlatform.Other}><GridContext value={{ grid }}>{view}</GridContext></KeysContext>, host, root as unknown as HostNode);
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

// What a host is asked to change: spans handed to a Text drawn as one paragraph, style writes,
// and nodes made, put in place or taken out.
export class HostWrites {
	spans: int32 = 0;
	styles: int32 = 0;
	nodes: int32 = 0;

	total(): int32 { return this.spans + this.styles + this.nodes; }
}

// A mock host that counts its writes into `writes` and keeps each paragraph's text on its node.
export function writeCountingHost(writes: HostWrites): Host {
	const base = mockHost();
	return {
		...base,
		createElement: (tag: string): HostNode => {
			writes.nodes += 1;
			return base.createElement(tag);
		},
		setStyle: (node: HostNode, style: Style): void => {
			writes.styles += 1;
			base.setStyle(node, style);
		},
		setStyleProp: (node: HostNode, name: string, value: StyleValue): void => {
			writes.styles += 1;
			(base.setStyleProp as (node: HostNode, name: string, value: StyleValue) => void)(node, name, value);
		},
		insertBefore: (parent: HostNode, node: HostNode, ref: HostNode | null): void => {
			writes.nodes += 1;
			base.insertBefore(parent, node, ref);
		},
		append: (parent: HostNode, child: HostNode): void => {
			writes.nodes += 1;
			base.append(parent, child);
		},
		removeChild: (parent: HostNode, node: HostNode): void => {
			writes.nodes += 1;
			base.removeChild(parent, node);
		},
		paragraph: (host: Host, node: HostNode, before: HostNode | null, kids: NeonNode | null, spans: Accessor<TextSpan[]> | null): void => {
			spanParagraph((n: HostNode, delivered: TextSpan[]): void => {
				writes.spans += 1;
				(n as unknown as MockNode).text = delivered.map((t: TextSpan): string => t.text).join("");
			}, node, kids, spans);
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
