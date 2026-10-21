export enum MenuMove {
	Previous,
	Next,
	First,
	Last,
}

export function moved(selected: int32, n: int32, m: MenuMove): int32 {
	return match (m) {
		MenuMove.Previous => selected > 0 ? selected - 1 : n - 1,
		MenuMove.Next => selected + 1 < n ? selected + 1 : 0,
		MenuMove.First => 0,
		MenuMove.Last => n - 1,
	};
}

test "previous and next wrap around the ends, first and last jump to them" {
	assert moved(0, 3, MenuMove.Previous) == 2;
	assert moved(2, 3, MenuMove.Previous) == 1;
	assert moved(2, 3, MenuMove.Next) == 0;
	assert moved(0, 3, MenuMove.Next) == 1;
	assert moved(1, 3, MenuMove.First) == 0;
	assert moved(1, 3, MenuMove.Last) == 2;
	assert moved(0, 1, MenuMove.Next) == 0 && moved(0, 1, MenuMove.Previous) == 0;
}
