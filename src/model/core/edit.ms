export struct Edit {
	from: int32;
	to: int32;
	text: string;
}

export struct Change {
	from: int32;
	removed: int32;
	inserted: int32;
}

export function changeUndoneBy(undoing: Edit): Change {
	return {
		from: undoing.from,
		removed: undoing.text.byteLength,
		inserted: undoing.to - undoing.from,
	};
}
