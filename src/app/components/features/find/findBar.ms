import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { Text, TextInputHandle, View } from "../../../../../../neon/src/components/primitives";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { searchKey, useKeys, withAlt, withCommand } from "../../../keys";
import { Look, useLook } from "../../../theme";
import { Backdrop, keepFocus } from "../../ui/backdrop";
import { Field } from "../../ui/field";
import { Box, NO_BOX } from "../../ui/overlay";
import { toggleSpan } from "../../content/rowSpans";
import { Finder } from "./finder";

const WIDTH: float64 = 360;
const NOTE_SMALLER: float64 = 2;

function status(look: Look, finder: Finder, moved: () => void): TextSpan[] {
	const toggle = (label: string, on: boolean, flip: () => void): TextSpan => toggleSpan(look, label, on, (): void => {
		flip();
		moved();
	});
	return [
		{ text: `${finder.note()}   ` },
		toggle("Aa", finder.caseSensitive(), finder.toggleCase),
		{ text: " " },
		toggle("Word", finder.wholeWord(), finder.toggleWord),
	];
}

export function FindBar(props: {
	finder: Finder;
	room: Accessor<float64>;
	moved: () => void;
	closed: () => void;
	covers: (box: Box) => void;
}): NeonNode {
	const finder = props.finder;
	const look = useLook();
	const keys = useKeys();
	const close = (): void => {
		finder.close();
		props.closed();
	};
	const findKey = (e: NeonEvent): void => {
		match (searchKey(e, keys)) {
			"Escape" => { close(); }
			"Enter" when e.altKey => {
				finder.selectAll();
				props.moved();
				props.closed();
			}
			"Enter" | "F3" => {
				finder.again(e.shiftKey);
				props.moved();
			}
			"c" when withAlt(e, keys) => {
				finder.toggleCase();
				props.moved();
			}
			"w" when withAlt(e, keys) => {
				finder.toggleWord();
				props.moved();
			}
			_ => { return; }
		}
		e.stopPropagation();
	};
	const replaceKey = (e: NeonEvent): void => {
		match (e.key) {
			"Escape" => { close(); }
			"Enter" => {
				if (withCommand(e, keys) && e.altKey) { finder.replaceEvery(); }
				else { finder.replace(); }
				props.moved();
			}
			_ => { return; }
		}
		e.stopPropagation();
	};
	createEffect<boolean>(
		(prev: boolean | null): boolean => finder.shown(),
		(shown: boolean, prev: boolean | null): Cleanup | null => {
			if (!shown) { props.covers(NO_BOX); }
			return null;
		},
	);
	return <Show when={finder.shown()}>
		<View
			onLayout={(e: NeonEvent): void => { props.covers({ x: e.x, y: e.y, width: e.width, height: e.height }); }}
			style={{
				position: "absolute",
				top: 0,
				right: look.padding * 2,
				width: Math.min(WIDTH, props.room() - look.padding * 4),
				padding: 6,
				gap: 4,
				backgroundColor: look.panel,
			}}>
			<Backdrop />
			<Field
				value={finder.query()}
				placeholder="Find"
				ref={(input: TextInputHandle): void => { onSettled((): Cleanup | null => { finder.attach(input); return null; }); }}
				onChangeText={(text: string): void => {
					finder.search(text);
					props.moved();
				}}
				onKeyDown={findKey}
			/>
			<Show when={finder.replacing()}>
				<Field
					value={finder.replacement()}
					placeholder="Replace"
					onChangeText={finder.setReplacement}
					onKeyDown={replaceKey}
				/>
			</Show>
			<View onPointerDown={keepFocus}>
				<Text
					style={{ fontSize: look.fontSize - NOTE_SMALLER, fontFamily: look.fontFamily, color: look.muted }}
					spans={status(look, finder, props.moved)}
				/>
			</View>
		</View>
	</Show>;
}
