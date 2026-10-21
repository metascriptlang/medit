import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { PANEL } from "../../../theme";
import { Box } from "../../ui/overlay";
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

export function HoverCard(props: {
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	card: Accessor<Card>;
}): NeonNode {
	return <PopupList
		shown={props.shown()}
		box={props.box()}
		capacity={props.card().rows.length as int32}
		count={props.card().rows.length as int32}
		selected={-1}
		columns={props.card().columns}
		row={(k: int32, columns: int32): Row => props.card().rows[k]}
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
		const [card, setCard] = createSignal<Card>(lines(["one", "two"]));
		const root = mounted(<HoverCard shown={true} box={{ x: 0, y: 0, width: 72, height: 42, color: "" }} card={card()} />);
		assert textsIn(root).join("|") == "one|two";
		setCard(lines(["three", "four", "five"]));
		flush();
		assert textsIn(root).join("|") == "three|four|five";
	}
}
