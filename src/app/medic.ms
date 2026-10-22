import { NeonNode } from "../../../neon/src/render/node";
import { runWindow, DesktopOptions, desktopOptions } from "../../../neon/src/platform/ion/window";
import { Clipboard } from "../../../neon/src/api/clipboard";
import { argv, exit } from "std/process";
import { exists, isDir } from "std/fs";
import { Clip } from "../commands/index";
import { Link } from "../lsp/session";
import { fileUri } from "../lsp/protocol/uri";
import { App } from "./app";
import { Platform } from "./platform";
import { canonical, desktopDisk, projectRoot } from "./files/desktopFiles";
import { processLink } from "./lsp/processLink";
import { ownProcessId } from "./lsp/serverProcess";

const FONT_PATH = "assets/JetBrainsMonoNL-Regular.ttf";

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

function main(): int32 {
	if (argv.length < 2) {
		console.log("usage: medic <file or folder>");
		return 2;
	}
	const path = argv[argv.length - 1];
	if (!exists(path)) {
		console.log(`medic: no file or folder at ${path}`);
		return 1;
	}
	const target = canonical(path);
	const folder = isDir(target);
	const root = folder ? target : canonical(projectRoot(target));
	const platform: Platform = {
		disk: desktopDisk(root),
		clip: systemClip,
		fail,
		link: (command: string): Link | null => processLink(command, root),
		rootUri: fileUri(root),
		processId: ownProcessId(),
	};
	// Parked: the title shows no unsaved marker until neon lets an app set its window title,
	// ~/metascript/.inbox/neon/2026-10-16-haro-window-title-from-an-app.md
	const opts: DesktopOptions = { ...desktopOptions(`medic ${path}`, 960, 640), font: FONT_PATH };
	return runWindow(opts, (): NeonNode => App(platform, folder ? null : target)) as int32;
}

exit(main());
