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
}
