import { Accessor } from "../../../../../neon/src/core/signal";

// `read()`, read as part of `version`: a computation that calls this reruns each time `version` is
// set, so state kept outside signals shows through a version bumped after it changes.
export function tracked<T>(version: Accessor<int32>, read: () => T): T {
	version();
	return read();
}
