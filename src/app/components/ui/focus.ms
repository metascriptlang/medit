import { Accessor } from "../../../../../neon/src/core/signal";
import { createEffect } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";

// Focuses through `focus` once mounted and again each time `shown` is set true, so an `equals: false`
// open signal set while already open takes the focus back.
export function focusWhenShown(shown: Accessor<boolean>, focus: () => void): void {
	createEffect<boolean>(
		(prev: boolean | null): boolean => shown(),
		(on: boolean, prev: boolean | null): Cleanup | null => {
			if (on) { focus(); }
			return null;
		},
	);
}
