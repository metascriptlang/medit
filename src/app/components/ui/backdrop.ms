import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent, preventDefault } from "../../../../../neon/src/render/event";
import { View } from "../../../../../neon/src/components/primitives";

export function keepFocus(e: NeonEvent): void { e.preventDefault(); }

// Fills its parent behind the children after it, so a press between them leaves the keys where they are.
export function Backdrop(): NeonNode {
	return <View style={{ position: "absolute", left: 0, top: 0, right: 0, bottom: 0 }} onPointerDown={keepFocus} />;
}
