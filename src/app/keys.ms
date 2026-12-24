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
	return keyMeant({ key: e.key, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey }, keys);
}
