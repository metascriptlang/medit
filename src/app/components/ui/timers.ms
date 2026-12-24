import { onCleanup } from "../../../../../neon/src/core/cleanup";
import { Waits, timers } from "../../../lsp/providers";

// Waits that stop with their owner: one still pending when the owner goes never runs.
export function createWaits(base: Waits = timers()): Waits {
	const pending = new Set<int32>();
	onCleanup((): void => {
		for (const timer of pending) { base.stopWaiting(timer); }
		pending.clear();
	});
	return {
		wait: (ms: int32, run: () => void): int32 => {
			let timer = -1;
			timer = base.wait(ms, (): void => {
				pending.delete(timer);
				run();
			});
			pending.add(timer);
			return timer;
		},
		stopWaiting: (timer: int32): void => {
			pending.delete(timer);
			base.stopWaiting(timer);
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../neon/src/core/owner";

	test "the waits still pending when their owner goes are stopped, the run and stopped ones are not" {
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
		const waits = createRoot<Waits>((d: () => void): Waits => {
			dispose = d;
			return createWaits(fake);
		});
		const run = waits.wait(10, (): void => {});
		const stop = waits.wait(10, (): void => {});
		const _pending = waits.wait(10, (): void => {});
		runs[0]();
		waits.stopWaiting(stop);
		dispose();
		assert run == 1 && stopped.length == 2 && stopped[0] == 2 && stopped[1] == 3;
	}
}
