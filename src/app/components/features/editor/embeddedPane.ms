import { NeonNode } from "../../../../../../neon/src/render/node";
import { Host, HostNode } from "../../../../../../neon/src/render/host";
import { View } from "../../../../../../neon/src/components/primitives";
import { DEFAULT_LOOK, Look, LookContext } from "../../../theme";
import { Backdrop } from "../../ui/backdrop";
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
			<Backdrop />
			<CellGrid>{pane}</CellGrid>
		</View>
	</LookContext>;
}

when (testBuild) {
	import { sleepAsync } from "std/core/promise";
	import { Editor } from "../../../../model/core/editor";
	import { primaryRange, start } from "../../../../model/core/selection";
	import { editorFor } from "../../../../model/editing/fileEditor";
	import { VoidWindow } from "../../ui/voidWindow";
	import { KeyPlatform } from "../../../../input/keymap";
	import { KeysContext } from "../../../keys";
	import { NeonEvent } from "../../../../../../neon/src/render/event";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
	import { FontFaces } from "../../../../../../neon/src/render/fontFaces";
	import { render } from "../../../../../../neon/src/render/host";
	import { Void } from "../../../../../../neon/src/components/primitives";
	import { AreaKeyAction, AreaKeyEvent, AreaKeyMod } from "../../../../../../neon/src/render/voidAreaHandle";
	import { WindowArea, deliverKey, deliverResize, windowHost, windowNode } from "../../../../../../neon/src/platform/void/windowHost";
	import { deliverAppEvent, sokolInput } from "../../../../../../neon/src/platform/sokol/input";
	import { AppEvent, AppEventType } from "../../../../../../void/src/host/window";
	import { KeyCode } from "../../../../../../void/src/platform/appEvent";
	import { readFileBytes } from "../../../../../../void/src/assets/imageFile";
	import { RemoteFile, readRemoteFilesWith } from "../../../../../../void/src/loader/file";
	import { LoadState } from "../../../../../../void/src/loader/load";
	import { addFont } from "../../../../../../void/src/void2d/font";
	import { loadFont } from "../../../../../../void/src/void2d/fontLoad";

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

	const FAR_RIGHT = `${" ".repeat(40)}needle`;

	function matchAndBarEnd(w: VoidWindow, note: string): [float64, float64] {
		const bar = w.boxAround(note);
		return [w.boxOf("needle").y, bar.y + bar.height];
	}

	test "a match stepped to with the view at the end of the file is drawn below the find bar" {
		const w = windowOf(editorFor("a.txt", `${FAR_RIGHT}\n${"line\n".repeat(55)}${FAR_RIGHT}`));
		w.press("F3");
		w.type("needle");
		w.wheel(-30);
		w.press("Enter");
		const [match, barEnd] = matchAndBarEnd(w, "2 of 2");
		assert match >= barEnd, `the match is drawn at ${match}, the bar ends at ${barEnd}`;
	}

	test "a match on the first line that reaches under the find bar is drawn below it, also once the bar grows, and back at the top when it closes" {
		const w = windowOf(editorFor("a.txt", `${FAR_RIGHT}\n${"line\n".repeat(55)}`));
		const top = w.boxOf("needle").y;
		w.press("F3");
		w.type("needle");
		const [match, barEnd] = matchAndBarEnd(w, "1 of 1");
		assert match >= barEnd, `the match is drawn at ${match}, the bar ends at ${barEnd}`;
		w.click(600, match + 5);
		w.runFromPalette("replace");
		const [moved, grownEnd] = matchAndBarEnd(w, "1 of 1");
		assert grownEnd > barEnd && moved >= grownEnd, `the match is drawn at ${moved}, the bar ends at ${grownEnd}`;
		w.press("Escape");
		assert w.boxOf("needle").y == top;
	}

	test "a match left of the view is stepped to whole, from the find bar and from the text" {
		const w = windowOf(editorFor("a.txt", `${"\n".repeat(10)}ab needle cd${" ".repeat(200)}needle`));
		const row = w.boxOf("needle cd");
		w.press("F3");
		w.type("needle");
		w.press("Enter");
		assert !w.draws("needle cd");
		w.press("Enter");
		assert w.draws("needle cd"), "from the find bar";
		w.click(200, row.y + 5);
		w.press("F3");
		assert !w.draws("needle cd");
		w.press("F3");
		assert w.draws("needle cd"), "from the text";
	}

	test "a next occurrence left of the view is selected in sight whole" {
		const w = windowOf(editorFor("a.txt", `${" ".repeat(200)}needle\nab needle cd\n`));
		w.press("End");
		w.runFromPalette("select next occurrence");
		assert !w.draws("needle cd");
		w.runFromPalette("select next occurrence");
		assert w.draws("needle cd");
	}

	test "a press on the status line or the margin leaves the keys with the text, and the views around the pane hear it" {
		const editor = editorFor("a.txt", "");
		let heard = 0;
		const w = new VoidWindow(<View style={{ flexGrow: 1 }} onPointerDown={(e: NeonEvent): void => { heard += 1; }}>
			<EmbeddedPane editor={editor} path="a.txt" clip={{
				write: (copied: string): void => {},
				read: (done: (pasted: string) => void): void => {},
			}} />
		</View>);
		const status = w.boxOf(" a.txt").y + 3;
		w.click(300, status);
		w.type("s");
		w.click(300, 2);
		w.type("m");
		assert editor.doc.text() == "sm", editor.doc.text();
		assert heard == 2;
	}

	test "a press on the find bar's note, its edge or a toggle leaves the keys with its field, and the toggle turns" {
		const w = windowOf(editorFor("a.txt", "a ab abc abcd ABCD\n"));
		w.press("F3");
		w.type("a");
		const note = w.boxOf("1 of 5");
		const y = note.y + 5;
		w.click(note.x + 3, y);
		w.type("b");
		assert w.boxOf("1 of 4").y == note.y;
		w.click(note.x - 3, y);
		w.type("c");
		assert w.boxOf("1 of 3").y == note.y;
		const noteCell = (DEFAULT_LOOK.fontSize - 2) * 0.6;
		w.click(note.x + "1 of 3   A".length * noteCell, y);
		assert w.boxOf("1 of 2").y == note.y;
		w.type("d");
		assert w.boxOf("1 of 1").y == note.y;
	}

	test "a press on the go to line bar's edge leaves the keys with its field, and Enter shows the place it covered" {
		const editor = editorFor("a.txt", `${" ".repeat(60)}needle\n${"line\n".repeat(55)}`);
		const w = windowOf(editor);
		const at = (): int32 => editor.selections.primaryRange().head;
		const y = w.boxOf("needle").y + 3;
		w.runFromPalette("go to line");
		w.type("1:6");
		w.click(600, y);
		w.type("3");
		w.press("Enter");
		assert at() == 62, `${at()}`;
		w.click(600, y);
		assert at() == 66, `${at()}`;
	}

	test "a press on a row of the palette or on its edge leaves the keys with its field" {
		const editor = editorFor("a.txt", "a\nb\n");
		const w = windowOf(editor);
		w.press("F1");
		w.type("select");
		const row = w.boxOf("select");
		w.click(row.x + 5, row.y + 5);
		w.type(" al");
		w.click(row.x - 3, row.y + 5);
		w.type("l");
		w.press("Enter");
		w.type("x");
		assert editor.doc.text() == "x", editor.doc.text();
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

	const LATE_FONT = "https://fonts.test/late.ttf";

	class LateFontPane {
		private readonly editor: Editor = editorFor("a.txt", `${"a".repeat(80)}\n`.repeat(20));
		private readonly window: VoidWindow;

		constructor(active: Accessor<boolean>) {
			this.window = new VoidWindow(<FontFaces faces={[{ family: "Late", src: LATE_FONT }]}>
				<EmbeddedPane editor={this.editor} path="a.txt" active={active()} look={{ ...DEFAULT_LOOK, fontFamily: "Late" }} clip={{
					write: (copied: string): void => {},
					read: (done: (pasted: string) => void): void => {},
				}} />
			</FontFaces>);
		}

		pressedAt(): int32 {
			this.window.layOut();
			this.window.click(500, 200);
			return this.editor.selections.primaryRange().head;
		}
	}

	test "a pane whose font comes after it is shown, or while it is hidden, has the cells of one opened once the font is in" {
		const file = new RemoteFile();
		readRemoteFilesWith((url, queued, revalidate, request): RemoteFile => file);
		const [always, _setAlways] = createSignal<boolean>(true);
		const [later, setLater] = createSignal<boolean>(false);
		const inFontBehind = new LateFontPane(always).pressedAt();
		const shown = new LateFontPane(always);
		const hidden = new LateFontPane(later);
		file.read = readFileBytes("../void/assets/font.ttf");
		file.state = LoadState.Ready;
		await loadFont(LATE_FONT).loaded;
		await sleepAsync(0);
		setLater(true);
		const opened = new LateFontPane(always).pressedAt();
		assert opened != inFontBehind;
		const pressed = [shown.pressedAt(), hidden.pressedAt()];
		assert pressed[0] == opened && pressed[1] == opened, `pressed at ${pressed.join(" and ")}, ${opened} in a pane opened later, ${inFontBehind} in the font behind`;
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
