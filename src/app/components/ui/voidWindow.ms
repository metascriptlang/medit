import { flush } from "../../../../../neon/src/core/runtime";
import { NeonEvent, neonEvent } from "../../../../../neon/src/render/event";
import { HostNode, NeonNode, render } from "../../../../../neon/src/render/host";
import { VoidArea } from "../../../../../neon/src/render/hostTypes";
import { createAreaHub } from "../../../../../neon/src/render/voidAreaHandle";
import { VoidHost, createVoidHostWith } from "../../../../../neon/src/platform/void/host";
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

	press(key: string, text: string = ""): void {
		const e: NeonEvent = { ...neonEvent("keydown"), key, text };
		flush((): void => {
			this.vh.keyDown(e);
			this.vh.commitText(text);
		});
		this.layOut();
	}

	type(text: string): void {
		for (const c of text) { this.press(c, c); }
	}

	runFromPalette(command: string): void {
		this.press("F1");
		this.type(command);
		this.press("Enter");
	}
}
