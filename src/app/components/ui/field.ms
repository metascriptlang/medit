import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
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
		onChangeText={props.onChangeText}
		onKeyDown={props.onKeyDown}
	/>;
}
