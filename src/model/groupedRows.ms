import { MenuMove } from "./completer";

export struct RowAt {
	group: int32;
	item: int32;
}

// The last index whose value is at most `value`, in values that only grow; -1 before the first.
function lastAtMost(values: int32[], value: int32): int32 {
	let low = 0;
	let high = (values.length as int32) - 1;
	let found = -1;
	while (low <= high) {
		const mid = (low + high) >> 1;
		if (values[mid] <= value) {
			found = mid;
			low = mid + 1;
		} else {
			high = mid - 1;
		}
	}
	return found;
}

// Items under keyed groups, laid out as rows: each group's header row, then a row per item.
// An item is named by its index across all groups; the header row and item row of any index are
// found by binary search over the groups' first rows, so a lookup does not walk the groups.
export class Groups<T> {
	readonly keys: string[];
	readonly items: T[][];
	readonly count: int32;
	private starts: int32[] = [];
	private firsts: int32[] = [];

	constructor(keys: string[], items: T[][]) {
		if (keys.length != items.length) { throw new Error(`groupedRows: ${keys.length} keys for ${items.length} groups`); }
		this.keys = keys;
		this.items = items;
		let row = 0;
		let first = 0;
		for (const group of items) {
			this.starts.push(row);
			this.firsts.push(first);
			row += 1 + (group.length as int32);
			first += group.length as int32;
		}
		this.count = first;
	}

	rowCount(): int32 {
		return (this.keys.length as int32) + this.count;
	}

	rowAt(row: int32): RowAt {
		const group = lastAtMost(this.starts, row);
		if (group < 0 || row >= this.rowCount()) { throw new Error(`groupedRows: no row ${row} among ${this.rowCount()}`); }
		return { group, item: row - this.starts[group] - 1 };
	}

	groupOf(k: int32): int32 {
		if (k < 0 || k >= this.count) { throw new Error(`groupedRows: no item ${k} among ${this.count}`); }
		return lastAtMost(this.firsts, k);
	}

	item(k: int32): T {
		const group = this.groupOf(k);
		return this.items[group][k - this.firsts[group]];
	}

	keyOf(k: int32): string {
		return this.keys[this.groupOf(k)];
	}

	rowOf(k: int32): int32 {
		const group = this.groupOf(k);
		return this.starts[group] + 1 + k - this.firsts[group];
	}

	// The item a row picks: its own, or the first of the group whose header it is; -1 past the end.
	itemOfRow(row: int32): int32 {
		if (row < 0 || row >= this.rowCount()) { return -1; }
		const at = this.rowAt(row);
		return this.firsts[at.group] + Math.max(0, at.item);
	}

	moved(k: int32, m: MenuMove): int32 {
		if (this.count == 0) { return -1; }
		return match (m) {
			MenuMove.Previous => k <= 0 ? this.count - 1 : k - 1,
			MenuMove.Next => k < 0 || k + 1 >= this.count ? 0 : k + 1,
			MenuMove.First => 0,
			MenuMove.Last => this.count - 1,
		};
	}
}

function lettered(): Groups<string> {
	return new Groups<string>(["a", "b", "c"], [["a1", "a2"], [], ["c1"]]);
}

test "a group's header row comes before its items, an empty group showing only its header" {
	const g = lettered();
	assert g.count == 3 && g.rowCount() == 6;
	assert g.rowAt(0).group == 0 && g.rowAt(0).item == -1;
	assert g.rowAt(2).group == 0 && g.rowAt(2).item == 1;
	assert g.rowAt(3).group == 1 && g.rowAt(3).item == -1;
	assert g.rowAt(4).group == 2 && g.rowAt(4).item == -1 && g.rowAt(5).item == 0;
	assert g.rowOf(0) == 1 && g.rowOf(1) == 2 && g.rowOf(2) == 5;
	assert g.item(2) == "c1" && g.keyOf(2) == "c" && g.keyOf(1) == "a";
}

test "a header row picks its group's first item, and a row past the end picks none" {
	const g = lettered();
	assert g.itemOfRow(0) == 0 && g.itemOfRow(2) == 1 && g.itemOfRow(4) == 2 && g.itemOfRow(5) == 2;
	assert g.itemOfRow(3) == 2;
	assert g.itemOfRow(6) == -1 && g.itemOfRow(-1) == -1;
}

test "a move wraps at both ends, the page moves go to the ends, and nothing to move stays at none" {
	const g = lettered();
	assert g.moved(2, MenuMove.Next) == 0 && g.moved(0, MenuMove.Previous) == 2;
	assert g.moved(-1, MenuMove.Next) == 0 && g.moved(-1, MenuMove.Previous) == 2;
	assert g.moved(1, MenuMove.First) == 0 && g.moved(0, MenuMove.Last) == 2;
	const none = new Groups<string>([], []);
	assert none.rowCount() == 0 && none.moved(-1, MenuMove.Next) == -1 && none.itemOfRow(0) == -1;
}

test "an item or row outside the groups is refused by name" {
	const g = lettered();
	let item = "";
	try { const _i = g.item(3); } catch (e) { item = (e as Error).message; }
	assert item == "groupedRows: no item 3 among 3";
	let row = "";
	try { const _r = g.rowAt(6); } catch (e) { row = (e as Error).message; }
	assert row == "groupedRows: no row 6 among 6";
	let shape = "";
	try { const _g = new Groups<string>(["a"], []); } catch (e) { shape = (e as Error).message; }
	assert shape == "groupedRows: 1 keys for 0 groups";
}

test "a lookup in many groups lands in the right one" {
	const keys: string[] = [];
	const items: int32[][] = [];
	for (let i = 0; i < 1000; i++) {
		keys.push(`f${i}`);
		items.push(i % 3 == 0 ? [] : [i, i]);
	}
	const g = new Groups<int32>(keys, items);
	assert g.count == 1332;
	assert g.keyOf(0) == "f1" && g.item(1331) == 998 && g.keyOf(1331) == "f998";
	assert g.rowAt(g.rowOf(700)).group == g.groupOf(700);
}
