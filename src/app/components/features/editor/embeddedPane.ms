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
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
	import { render } from "../../../../../../neon/src/render/host";
	import { VoidHost, createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
	import { addFont } from "../../../../../../void/src/void2d/font";
	import { Scene2D } from "../../../../../../void/src/void2d/node";
	import { create } from "../../../../../../void/src/void2d/scene";
	import { rgba } from "../../../../../../void/src/void2d/types";
	import { Editor } from "../../../../model/core/editor";
	import { primaryRange, start } from "../../../../model/core/selection";
	import { editorFor } from "../../../../model/editing/fileEditor";

	const FONT_PATH = "assets/JetBrainsMonoNL-Regular.ttf";

	class VoidWindow {
		readonly editor: Editor;
		private readonly vh: VoidHost;

		constructor(text: string) {
			const font = addFont(FONT_PATH);
			if (!font.ok) { throw new Error(`cannot load ${FONT_PATH}: the tests run from the repository's root`); }
			this.editor = editorFor("a.txt", text);
			this.vh = createVoidHostWith(Scene2D.create(rgba(0, 0, 0, 1)), font.value);
			render(<EmbeddedPane editor={this.editor} path="a.txt" clip={{
				write: (copied: string): void => {},
				read: (done: (pasted: string) => void): void => {},
			}} />, this.vh.host, this.vh.root);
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
	}

	test "Enter in the find bar goes to the next match each time, and Escape gives the keys back to the text" {
		const w = new VoidWindow("ab ab ab\n");
		const at = (): int32 => w.editor.selections.primaryRange().start();
		w.press("F3");
		w.type("ab");
		w.press("Enter");
		assert at() == 3, `after one Enter: ${at()}`;
		w.press("Enter");
		assert at() == 6, `after two: ${at()}`;
		w.press("Escape");
		w.type("x");
		assert w.editor.doc.text() == "ab ab x\n", w.editor.doc.text();
	}

	test "Enter that closes the go to line bar or the rename field gives the keys back to the text" {
		const w = new VoidWindow("a\nb\nc\n");
		w.press("F1");
		w.type("go to line");
		w.press("Enter");
		w.type("2");
		w.press("Enter");
		w.type("x");
		assert w.editor.doc.text() == "a\nxb\nc\n", w.editor.doc.text();
		w.press("F2");
		w.type("y");
		assert w.editor.doc.text() == "a\nxb\nc\n", w.editor.doc.text();
		w.press("Enter");
		w.type("z");
		assert w.editor.doc.text() == "a\nxzb\nc\n", w.editor.doc.text();
	}
}
