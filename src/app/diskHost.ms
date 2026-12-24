import { Clipboard } from "../../../neon/src/api/clipboard";
import { exit } from "std/process";
import { Clip } from "../commands/index";
import { Link } from "../lsp/session";
import { fileUri } from "../lsp/protocol/uri";
import { desktopDisk } from "./files/desktopFiles";
import { Platform } from "./platform";

function fail(message: string): void {
	console.log(`medic: ${message}`);
	exit(1);
}

const systemClip: Clip = {
	write: (text: string): void => {
		try {
			Clipboard.setString(text);
		} catch (e) {
			console.log(`medic: copy failed: ${e}`);
		}
	},
	read: (done: (text: string) => void): void => {
		Clipboard.getString().then((text: string): void => { done(text); });
	},
};

export function diskHost(root: string, link: ((command: string) => Link | null) | null, processId: int32 | null): Platform {
	return { disk: desktopDisk(root), clip: systemClip, fail, link, rootUri: fileUri(root), processId };
}
