import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../neon/src/render/event";
import { editCommand } from "../../../../../neon/src/render/editKeys";
import { targetPlatform } from "../../../../../neon/src/scroll/platform";
import { printable } from "../../../input/keyRoute";
import { Accessor } from "../../../../../neon/src/core/signal";
import { Style } from "../../../../../neon/src/render/style";
import { TextInput, TextInputHandle } from "../../../../../neon/src/components/primitives";
import { Look, useLook } from "../../theme";

const FIELD_ROOM: float64 = 12;

export function fieldStyle(look: Look): Style {
	return {
		height: look.fontSize + FIELD_ROOM,
		paddingLeft: 6,
		backgroundColor: look.field,
		color: look.foreground,
		fontSize: look.fontSize,
		fontFamily: look.fontFamily,
	};
}

// A field's key handler that also stops each key the field types or edits with: Neon lets those go
// on to the nodes above, where they would pass for keys nobody took.
export function fieldKeys(heard: (e: NeonEvent) => void): (e: NeonEvent) => void {
	return (e: NeonEvent): void => {
		heard(e);
		if (e.isComposing || printable(e.text) || editCommand(targetPlatform(), e) !== null) { e.stopPropagation(); }
	};
}

export function Field(props: {
	value: Accessor<string>;
	placeholder: string;
	onChangeText: (text: string) => void;
	onKeyDown: (e: NeonEvent) => void;
	ref?: ((input: TextInputHandle) => void) | null;
}): NeonNode {
	const look = useLook();
	const style = fieldStyle(look);
	return <TextInput
		style={style}
		value={props.value()}
		placeholder={props.placeholder}
		placeholderTextColor={look.muted}
		ref={props.ref}
		blurOnSubmit={false}
		onChangeText={props.onChangeText}
		onKeyDown={fieldKeys(props.onKeyDown)}
	/>;
}
