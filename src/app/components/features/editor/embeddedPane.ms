import { NeonNode } from "../../../../../../neon/src/render/node";
import { Host, HostNode } from "../../../../../../neon/src/render/host";
import { View } from "../../../../../../neon/src/components/primitives";
import { DEFAULT_LOOK, Look, LookContext } from "../../../theme";
import { CellGrid } from "../../ui/grid";
import { EditorPane, EditorPaneProps } from "./editorPane";

export interface EmbeddedPaneProps extends EditorPaneProps {
	look?: Look | null;
}

// An editor pane in another app's window: it fills the space its parent gives it, in its own look
// and on cells it measures itself.
export function EmbeddedPane(props: EmbeddedPaneProps): NeonNode {
	const look = props.look === null ? DEFAULT_LOOK : props.look as Look;
	const active = props.active;
	const pane = (host: Host, parent: HostNode, before: HostNode | null): void => {
		EditorPane(props)(host, parent, before);
	};
	return <LookContext value={look}>
		<View
			style={{
				display: active === null || active() ? "flex" : "none",
				flexGrow: 1,
				flexShrink: 1,
				flexBasis: 0,
				padding: look.padding,
				backgroundColor: look.background,
				overflow: "hidden",
			}}>
			<CellGrid>{pane}</CellGrid>
		</View>
	</LookContext>;
}

when (testBuild) {
	import { Editor } from "../../../../model/core/editor";
	import { primaryRange, start } from "../../../../model/core/selection";
	import { editorFor } from "../../../../model/editing/fileEditor";
	import { VoidWindow } from "../../ui/voidWindow";
	import { KeyPlatform } from "../../../../input/keymap";
	import { KeysContext } from "../../../keys";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { render } from "../../../../../../neon/src/render/host";
	import { Void } from "../../../../../../neon/src/components/primitives";
	import { AreaKeyAction, AreaKeyEvent, AreaKeyMod } from "../../../../../../neon/src/render/voidAreaHandle";
	import { WindowArea, deliverKey, deliverResize, windowHost, windowNode } from "../../../../../../neon/src/platform/void/windowHost";
	import { deliverAppEvent, sokolInput } from "../../../../../../neon/src/platform/sokol/input";
	import { AppEvent, AppEventType } from "../../../../../../void/src/host/window";
	import { KeyCode } from "../../../../../../void/src/platform/appEvent";
	import { addFont } from "../../../../../../void/src/void2d/font";

	function windowOf(editor: Editor): VoidWindow {
		return new VoidWindow(<EmbeddedPane editor={editor} path="a.txt" clip={{
			write: (copied: string): void => {},
			read: (done: (pasted: string) => void): void => {},
		}} />);
	}

	test "Enter in the find bar goes to the next match each time, and Escape gives the keys back to the text" {
		const editor = editorFor("a.txt", "ab ab ab\n");
		const w = windowOf(editor);
		const at = (): int32 => editor.selections.primaryRange().start();
		w.press("F3");
		w.type("ab");
		w.press("Enter");
		assert at() == 3, `after one Enter: ${at()}`;
		w.press("Enter");
		assert at() == 6, `after two: ${at()}`;
		w.press("Escape");
		w.type("x");
		assert editor.doc.text() == "ab ab x\n", editor.doc.text();
	}

	test "Enter that closes the go to line bar or the rename field gives the keys back to the text" {
		const editor = editorFor("a.txt", "a\nb\nc\n");
		const w = windowOf(editor);
		w.runFromPalette("go to line");
		w.type("2");
		w.press("Enter");
		w.type("x");
		assert editor.doc.text() == "a\nxb\nc\n", editor.doc.text();
		w.press("F2");
		w.type("y");
		assert editor.doc.text() == "a\nxb\nc\n", editor.doc.text();
		w.press("Enter");
		w.type("z");
		assert editor.doc.text() == "a\nxzb\nc\n", editor.doc.text();
	}

	test "the palette opened from the palette starts empty and runs the next command picked" {
		const editor = editorFor("a.txt", "a\nb\n");
		const w = windowOf(editor);
		w.runFromPalette("palette");
		w.type("select all");
		w.press("Enter");
		w.type("x");
		assert editor.doc.text() == "x", editor.doc.text();
	}

	const CTRL: uint32 = 2;
	const SUPER: uint32 = 8;

	class CanvasWindow {
		private readonly area: WindowArea;

		constructor(editor: Editor, keys: KeyPlatform, private held: uint32) {
			const font = addFont("assets/JetBrainsMonoNL-Regular.ttf");
			if (!font.ok) { throw new Error("the tests run from the repository's root"); }
			const opened: WindowArea[] = [];
			const host = windowHost({
				name: "canvas",
				font: font.value,
				pixelWidth: (): int32 => 700,
				pixelHeight: (): int32 => 350,
				requestFrame: (): void => {},
				dirty: (): void => {},
				setImeRect: (x: int32, y: int32, width: int32, height: int32): void => {},
				opened: (area: WindowArea): void => { opened.push(area); },
				released: (area: WindowArea): void => {},
			});
			render(<KeysContext value={keys}>
				<Void>
					<EmbeddedPane editor={editor} path="a.ms" clip={{
						write: (copied: string): void => {},
						read: (done: (pasted: string) => void): void => {},
					}} />
				</Void>
			</KeysContext>, host, windowNode("window"));
			this.area = opened[0];
			deliverResize(this.area, 700, 350, 1);
			flush();
			this.area.vh.layout(700, 350);
			flush();
		}

		press(key: KeyCode): void {
			const input = sokolInput(this.area);
			for (const type of [AppEventType.KeyDown, AppEventType.KeyUp]) {
				const e: AppEvent = { type, keyCode: key as int32, modifiers: this.held, touches: [] };
				deliverAppEvent(input, e);
			}
		}

		pressFn(): void {
			const none = 0 as BitSet<AreaKeyMod>;
			const e: AreaKeyEvent = { action: AreaKeyAction.Press, key: 0, scancode: 0, mods: none, consumedMods: none, unshifted: 0, text: "", imeHandled: false };
			deliverKey(this.area, e, "Fn");
		}
	}

	test "a chord goes on after its modifier, or another one, is pressed again between its keys" {
		for (const [keys, held] of [[KeyPlatform.Other, CTRL], [KeyPlatform.Apple, SUPER]] as Array<[KeyPlatform, uint32]>) {
			const editor = editorFor("a.ms", "ab");
			const w = new CanvasWindow(editor, keys, held);
			const commented = (between: () => void): string => {
				w.press(KeyCode.A);
				w.press(KeyCode.K);
				between();
				w.press(KeyCode.Slash);
				const text = editor.doc.text();
				w.press(KeyCode.Z);
				return text;
			};
			for (let key = KeyCode.LeftShift as int32; key <= (KeyCode.RightSuper as int32); key++) {
				const text = commented((): void => { w.press(key as KeyCode); });
				assert text == "/* ab */", `${key}: ${text}`;
			}
			const text = commented((): void => { w.pressFn(); });
			assert text == "/* ab */", text;
		}
	}
}
