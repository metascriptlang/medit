import { createContext, useContext } from "../../../neon/src/render/context";
import { NeonEvent } from "../../../neon/src/render/event";
import { TargetPlatform, targetPlatform } from "../../../neon/src/scroll/platform";
import { KeyPlatform, KeyPress, keyMeant } from "../input/keymap";

function keysOf(platform: TargetPlatform): KeyPlatform {
	return match (platform) {
		TargetPlatform.MacOS | TargetPlatform.IOS => KeyPlatform.Apple,
		TargetPlatform.Windows | TargetPlatform.Linux | TargetPlatform.Android => KeyPlatform.Other,
	};
}

export const KeysContext = createContext<KeyPlatform>(keysOf(targetPlatform()));

export function useKeys(): KeyPlatform {
	return useContext(KeysContext);
}

export function keyPress(e: NeonEvent, keys: KeyPlatform): KeyPress {
	return keyMeant({ key: e.key, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey, repeat: e.repeat }, keys);
}

// A field's own chords: with alt, and on a Mac control too, because option alone types a character.
export function withAlt(e: NeonEvent, keys: KeyPlatform): boolean {
	return e.altKey && (keys == KeyPlatform.Other || e.ctrlKey);
}

// The key a search field hears: on a Mac command+G steps through the matches as F3 does.
export function searchKey(e: NeonEvent, keys: KeyPlatform): string {
	return keys == KeyPlatform.Apple && e.metaKey && e.key == "g" ? "F3" : e.key;
}

export function withCommand(e: NeonEvent, keys: KeyPlatform): boolean {
	return keys == KeyPlatform.Apple ? e.metaKey : e.ctrlKey;
}
