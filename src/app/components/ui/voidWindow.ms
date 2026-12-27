import { flush } from "../../../../../neon/src/core/runtime";
import { DOM_DELTA_LINE, NeonEvent, neonEvent } from "../../../../../neon/src/render/event";
import { HostNode, NeonNode, render } from "../../../../../neon/src/render/host";
import { MeasureError, MeasureRect, TextSpan, VoidArea } from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import { createAreaHub } from "../../../../../neon/src/render/voidAreaHandle";
import { FirstPointer, VoidHost, VoidNode, createVoidHostWith } from "../../../../../neon/src/platform/void/host";
import { addFont } from "../../../../../void/src/void2d/font";
import { Scene2D } from "../../../../../void/src/void2d/node";
import { create } from "../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../void/src/void2d/types";

const FONT_PATH = "assets/JetBrainsMonoNL-Regular.ttf";

export class VoidWindow {
	private readonly vh: VoidHost;

	constructor(view: NeonNode) {
		const font = addFont(FONT_PATH);
		if (!font.ok) { throw new Error(`cannot load ${FONT_PATH}: the tests run from the repository's root`); }
		const vh = createVoidHostWith(Scene2D.create(rgba(0, 0, 0, 1)), font.value);
		vh.host.voidArea = (node: HostNode): VoidArea => ({
			host: vh.host,
			root: node,
			hub: createAreaHub({
				initialPixelWidth: 0,
				initialPixelHeight: 0,
				requestFrame: (): void => {},
				setImeRect: (x: int32, y: int32, width: int32, height: int32): void => {},
			}),
			release: (): void => {},
		});
		const setStyle = vh.host.setStyle;
		vh.host.setStyle = (node: HostNode, style: Style): void => {
			setStyle(node, (node as VoidNode).tag == "void" ? { ...style, flexGrow: 1 } : style);
		};
		this.vh = vh;
		render(view, vh.host, vh.root);
		this.layOut();
	}

	layOut(): void {
		flush();
		this.vh.layout(700, 350);
		flush();
	}

	press(key: string, text: string = "", ctrl: boolean = false, repeat: boolean = false): void {
		const e: NeonEvent = { ...neonEvent("keydown"), key, text, ctrlKey: ctrl, repeat };
		flush((): void => {
			this.vh.keyDown(e);
			this.vh.commitText(text);
		});
		this.layOut();
	}

	type(text: string): void {
		for (const c of text) { this.press(c, c); }
	}

	click(x: float64, y: float64): void {
		flush((): void => {
			const at: FirstPointer = { type: "pointerdown", x: x as float32, y: y as float32, button: 1, pressed: true, mods: 0, dx: 0, dy: 0, deltaMode: 0 };
			if (!this.vh.pointerFirst("onPointerDownCapture", at)) { this.vh.pointerDown(at.x, at.y, 1); }
			this.vh.pointerUp(at.x, at.y, 1);
		});
		this.layOut();
	}

	wheel(notches: float64): void {
		flush((): void => { const _taken = this.vh.wheel(100, 100, 0, notches as float32, DOM_DELTA_LINE); });
		this.layOut();
	}

	boxOf(text: string): MeasureRect { return this.measured(this.drawing(text)); }

	boxAround(text: string): MeasureRect { return this.measured(this.vh.tree.parentOf(this.drawing(text)) as VoidNode); }

	draws(text: string): boolean { return this.nodeOf(text) !== null; }

	private drawing(text: string): VoidNode {
		const n = this.nodeOf(text);
		if (n === null) { throw new Error(`the window draws no "${text}"`); }
		return n as VoidNode;
	}

	private nodeOf(text: string): VoidNode | null {
		const tree = this.vh.tree;
		for (const n of tree.nodes) {
			const spans = n === null ? null : tree.spansOf(n as VoidNode);
			if (spans !== null && (spans as TextSpan[]).some((s: TextSpan): boolean => s.text.includes(text))) { return n as VoidNode; }
		}
		return null;
	}

	private measured(n: VoidNode): MeasureRect {
		const measure = this.vh.host.measureInWindow as (node: HostNode) => Result<MeasureRect, MeasureError>;
		const box = measure(n as unknown as HostNode);
		if (!box.ok) { throw new Error("the window has not laid this out"); }
		return box.value;
	}

	runFromPalette(command: string): void {
		this.press("F1");
		this.type(command);
		this.press("Enter");
	}
}
