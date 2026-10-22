import { MenuMove } from "../model/lists/menu";

export enum ListKey {
	Previous,
	Next,
	First,
	Last,
	Confirm,
	Cancel,
}

export function listKeyOf(key: string): ListKey | null {
	return match (key) {
		"ArrowUp" => ListKey.Previous,
		"ArrowDown" => ListKey.Next,
		"PageUp" => ListKey.First,
		"PageDown" => ListKey.Last,
		"Enter" | "NumpadEnter" => ListKey.Confirm,
		"Escape" => ListKey.Cancel,
		_ => null,
	};
}

export function moveOf(k: ListKey): MenuMove | null {
	return match (k) {
		ListKey.Previous => MenuMove.Previous,
		ListKey.Next => MenuMove.Next,
		ListKey.First => MenuMove.First,
		ListKey.Last => MenuMove.Last,
		ListKey.Confirm | ListKey.Cancel => null,
	};
}

test "the arrows step, the page keys jump to the ends, Enter confirms and Escape cancels" {
	assert listKeyOf("ArrowUp") == ListKey.Previous && listKeyOf("ArrowDown") == ListKey.Next;
	assert listKeyOf("PageUp") == ListKey.First && listKeyOf("PageDown") == ListKey.Last;
	assert listKeyOf("Enter") == ListKey.Confirm && listKeyOf("NumpadEnter") == ListKey.Confirm;
	assert listKeyOf("Escape") == ListKey.Cancel;
	assert listKeyOf("a") === null && listKeyOf("Tab") === null;
}

test "a key that moves names its move, and confirm and cancel move nothing" {
	assert moveOf(ListKey.Previous) == MenuMove.Previous && moveOf(ListKey.Next) == MenuMove.Next;
	assert moveOf(ListKey.First) == MenuMove.First && moveOf(ListKey.Last) == MenuMove.Last;
	assert moveOf(ListKey.Confirm) === null && moveOf(ListKey.Cancel) === null;
}
