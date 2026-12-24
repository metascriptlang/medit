import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createHeld } from "../../ui/tracked";

// What the status line says loudly: why the last save failed, else the last notice until a key
// clears it; and whether the last save went through.
export interface Notes {
	loud: Accessor<string | null>;
	saved: Accessor<boolean>;
	tell: (message: string) => void;
	quiet: () => void;
	stored: (refusal: string | null) => void;
}

function sameNote(a: string | null, b: string | null): boolean {
	return a === null ? b === null : b !== null && (a as string) == (b as string);
}

export function createNotes(): Notes {
	const notice = createHeld<string | null>(null, sameNote);
	const refusal = createHeld<string | null>(null, sameNote);
	const saved = createHeld<boolean>(false);
	return {
		loud: createMemo<string | null>((): string | null => {
			const r = refusal.value();
			return r !== null ? r : notice.value();
		}, { equals: sameNote }),
		saved: saved.value,
		tell: (message: string): void => { notice.set(message); },
		quiet: (): void => { notice.set(null); },
		stored: (failed: string | null): void => {
			refusal.set(failed);
			saved.set(failed === null);
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";

	test "a failed save stays loud over notices until a save goes through, and a key quiets a notice" {
		const notes = createRoot<Notes>((d: () => void): Notes => createNotes());
		notes.tell("no diagnostics");
		flush();
		assert notes.loud() == "no diagnostics";
		notes.stored("disk full");
		notes.tell("later");
		flush();
		assert notes.loud() == "disk full" && !notes.saved();
		notes.stored(null);
		notes.quiet();
		flush();
		assert notes.loud() === null && notes.saved();
	}
}
