import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { Waits } from "../../../../lsp/providers";
import { createWaits } from "../../ui/timers";

const BLINK_MS: int32 = 530;

export interface Blink {
	on: Accessor<boolean>;
	restart: () => void;
	hold: () => void;
}

// A caret's blink, shown at once on each restart and steady while held; its timer stops with its owner.
export function createBlink(base: Waits | null = null): Blink {
	const waits = base === null ? createWaits() : createWaits(base as Waits);
	const [on, setOn] = createSignal<boolean>(true);
	let shown = true;
	let timer = -1;
	const show = (next: boolean): void => {
		shown = next;
		setOn(next);
	};
	const arm = (): void => {
		timer = waits.wait(BLINK_MS, (): void => {
			show(!shown);
			arm();
		});
	};
	const hold = (): void => {
		if (timer >= 0) { waits.stopWaiting(timer); }
		timer = -1;
		show(true);
	};
	return {
		on,
		restart: (): void => {
			hold();
			arm();
		},
		hold,
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";

	test "a blink turns the caret off and on each beat, on again at a restart or a hold, and stops with its owner" {
		const runs: (() => void)[] = [];
		const stopped: int32[] = [];
		const fake: Waits = {
			wait: (ms: int32, run: () => void): int32 => {
				runs.push(run);
				return runs.length as int32;
			},
			stopWaiting: (timer: int32): void => { stopped.push(timer); },
		};
		let dispose: () => void = (): void => {};
		const blink = createRoot<Blink>((d: () => void): Blink => {
			dispose = d;
			return createBlink(fake);
		});
		blink.restart();
		runs[0]();
		flush();
		assert !blink.on();
		runs[1]();
		flush();
		assert blink.on();
		runs[2]();
		blink.restart();
		flush();
		assert blink.on() && stopped[0] == 4;
		runs[4]();
		blink.hold();
		flush();
		assert blink.on() && stopped.length == 2 && stopped[1] == 6;
		blink.restart();
		dispose();
		assert stopped.length == 3 && stopped[2] == 7;
	}
}
