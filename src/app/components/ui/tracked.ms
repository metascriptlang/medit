import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../neon/src/core/cleanup";

// `read()`, read as part of `version`: a computation that calls this reruns each time `version` is
// set, so state kept outside signals shows through a version bumped after it changes.
export function tracked<T>(version: Accessor<int32>, read: () => T): T {
	version();
	return read();
}

// A version that counts the changes a headless model reports, for as long as the owner lives.
export function createTick(subscribe: (changed: () => void) => () => void): Accessor<int32> {
	const [version, setVersion] = createSignal<int32>(0);
	let count = 0;
	const stop = subscribe((): void => {
		count += 1;
		setVersion(count);
	});
	onCleanup(stop);
	return version;
}

when (testBuild) {
	import { createRoot } from "../../../../../neon/src/core/owner";
	import { flush } from "../../../../../neon/src/core/runtime";

	test "a tick counts each change and stops listening when its owner goes" {
		let listener: (() => void) | null = null;
		let stopped = false;
		const subscribe = (changed: () => void): () => void => {
			listener = changed;
			return (): void => { stopped = true; };
		};
		let dispose: () => void = (): void => {};
		const tick = createRoot<Accessor<int32>>((d: () => void): Accessor<int32> => {
			dispose = d;
			return createTick(subscribe);
		});
		assert tick() == 0;
		(listener as () => void)();
		(listener as () => void)();
		flush();
		assert tick() == 2 && !stopped;
		dispose();
		assert stopped;
	}
}
