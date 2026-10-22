import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { PANEL } from "../../../theme";
import { Box, NO_BOX } from "../../ui/overlay";
import { PopupList } from "../../ui/popupList";
import { popupSize } from "../../ui/popup";
import { Card } from "../../content/card";
import { Row } from "../../content/lineRow";

const GAP: float64 = 2;

export function cardSize(card: Card, rowHeight: float64, cellWidth: float64): [float64, float64] {
	return popupSize(card.columns, card.rows.length as int32, cellWidth, rowHeight);
}

// Above the row at `rowTop`, else below it, and inside the area's width.
export function placed(card: Card, x: float64, rowTop: float64, rowHeight: float64, cellWidth: float64, areaWidth: float64): Box {
	const [width, height] = cardSize(card, rowHeight, cellWidth);
	const above = rowTop - height - GAP;
	return {
		x: Math.max(0, Math.min(x, areaWidth - width)),
		y: above >= 0 ? above : rowTop + rowHeight + GAP,
		width,
		height,
		color: PANEL,
	};
}

// A card where it was placed.
export struct CardAt {
	card: Card;
	box: Box;
}

export const NO_CARD: Card = { rows: [], columns: 0 };

export function HoverCard(props: {
	at: Accessor<CardAt | null>;
}): NeonNode {
	const card = (): Card => props.at() === null ? NO_CARD : (props.at() as CardAt).card;
	return <PopupList
		shown={props.at() !== null}
		box={props.at() === null ? NO_BOX : (props.at() as CardAt).box}
		capacity={card().rows.length as int32}
		count={card().rows.length as int32}
		selected={-1}
		columns={card().columns}
		row={(k: int32, columns: int32): Row => card().rows[k]}
	/>;
}

when (testBuild) {
	import { createSignal } from "../../../../../../neon/src/core/signal";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { mounted, textsIn } from "../../ui/testing";

	function lines(texts: string[]): Card {
		return { rows: texts.map((t: string): Row => ({ spans: [{ text: t }] })), columns: 5 };
	}

	test "a card sits above its row unless there is no room, inside the area" {
		const card = lines(["a", "b", "c"]);
		const up = placed(card, 500, 100, 20, 10, 300);
		assert up.y == 100 - 62 - 2 && up.x == 300 - 72;
		const down = placed(card, 10, 20, 20, 10, 1000);
		assert down.y == 42 && down.x == 10;
	}

	test "a hover card shows every row of its card and follows a new card" {
		const box: Box = { x: 0, y: 0, width: 72, height: 42, color: "" };
		const [at, setAt] = createSignal<CardAt | null>({ card: lines(["one", "two"]), box });
		const root = mounted(<HoverCard at={at()} />);
		assert textsIn(root).join("|") == "one|two";
		setAt({ card: lines(["three", "four", "five"]), box });
		flush();
		assert textsIn(root).join("|") == "three|four|five";
		setAt(null);
		flush();
		assert textsIn(root).length == 0;
	}
}
