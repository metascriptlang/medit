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

export function createVersion(): [Accessor<int32>, () => void] {
	const [version, setVersion] = createSignal<int32>(0);
	let count = 0;
	return [version, (): void => {
		count += 1;
		setVersion(count);
	}];
}

export interface Held<T> {
	now: () => T;
	value: Accessor<T>;
	set: (next: T) => void;
}

export function createHeld<T>(initial: T, equals: ((a: T, b: T) => boolean) | null = null): Held<T> {
	let current = initial;
	const [value, setValue] = equals === null
		? createSignal<T>(initial)
		: createSignal<T>(initial, { equals: equals as (a: T, b: T) => boolean });
	return {
		now: (): T => current,
		value,
		set: (next: T): void => {
			current = next;
			setValue((prev: T): T => next);
		},
	};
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

	test "a version counts each call of its callback" {
		const [version, changed] = createVersion();
		changed();
		changed();
		flush();
		assert version() == 2;
	}

	test "a held value reads back at once, and through its accessor from the next flush" {
		const held = createHeld<int32>(1);
		held.set(2);
		assert held.now() == 2 && held.value() == 1;
		flush();
		assert held.value() == 2;
		const same = createHeld<string>("a", (a: string, b: string): boolean => a.length == b.length);
		same.set("b");
		flush();
		assert same.value() == "a" && same.now() == "b";
	}
}
