import { flush } from "../../../../../neon/src/core/runtime";
import { NeonEvent, neonEvent } from "../../../../../neon/src/render/event";
import { HostNode, NeonNode, render } from "../../../../../neon/src/render/host";
import { VoidArea } from "../../../../../neon/src/render/hostTypes";
import { createAreaHub } from "../../../../../neon/src/render/voidAreaHandle";
import { FirstPointer, VoidHost, createVoidHostWith } from "../../../../../neon/src/platform/void/host";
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
		this.vh = vh;
		render(view, vh.host, vh.root);
		this.layOut();
	}

	private layOut(): void {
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

	runFromPalette(command: string): void {
		this.press("F1");
		this.type(command);
		this.press("Enter");
	}
}
