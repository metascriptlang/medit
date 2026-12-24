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
