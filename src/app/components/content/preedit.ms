import { NeonNode } from "../../../../../neon/src/render/node";
import { Accessor } from "../../../../../neon/src/core/signal";
import { Text, View } from "../../../../../neon/src/components/primitives";
import { useLook } from "../../theme";
import { Box } from "../ui/overlay";

export function Preedit(props: {
	text: Accessor<string>;
	at: Accessor<Box>;
	cellWidth: Accessor<float64>;
}): NeonNode {
	const look = useLook();
	return <View
		style={{
			position: "absolute",
			left: props.at().x,
			top: props.at().y,
			backgroundColor: look.background,
			pointerEvents: "none",
		}}>
		<Text
			style={{
				fontSize: look.fontSize,
				fontFamily: look.fontFamily,
				color: look.foreground,
				height: props.at().height,
				textDecorationLine: "underline",
			}}
			cellWidth={props.cellWidth()}>
			{props.text()}
		</Text>
	</View>;
}
