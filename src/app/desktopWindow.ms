import {
	MessageStyle, WindowEventCloseRequested, messageBox, onExitRequested, onWindowEvent, preventClose, preventExit,
} from "../../../ion/src/index";
import { setWindowTitle } from "../../../neon/src/platform/ion/window";
import { CloseQuestion } from "../model/workspace/closing";
import { OwnWindow } from "./platform";

when (macos) {
	import { MenuItem, MenuRole, ModCmd, ModShift, Submenu, listen, quit, setAppMenu } from "../../../ion/src/index";

	const CLOSE_WINDOW = "close_window";

	function menuBar(): Submenu[] {
		return [
			{ title: "", items: [
				MenuItem.standard(MenuRole.About), MenuItem.separator(),
				MenuItem.standard(MenuRole.Hide), MenuItem.standard(MenuRole.HideOthers), MenuItem.standard(MenuRole.ShowAll), MenuItem.separator(),
				MenuItem.standard(MenuRole.Quit),
			] },
			{ title: "File", items: [MenuItem.action(CLOSE_WINDOW, "Close Window", "w", ModCmd | ModShift)] },
			{ title: "Edit", items: [
				MenuItem.standard(MenuRole.Undo), MenuItem.standard(MenuRole.Redo), MenuItem.separator(),
				MenuItem.standard(MenuRole.Cut), MenuItem.standard(MenuRole.Copy), MenuItem.standard(MenuRole.Paste), MenuItem.standard(MenuRole.SelectAll),
			] },
			{ title: "View", items: [MenuItem.standard(MenuRole.Fullscreen)] },
			{ title: "Window", items: [MenuItem.standard(MenuRole.Minimize), MenuItem.standard(MenuRole.Zoom)] },
		];
	}
}

export function showMenuBar(): Result<void, string> {
	when (macos) {
		listen((name: string, id: string): void => {
			if (name == "menu.click" && id == CLOSE_WINDOW) { quit(); }
		});
		return setAppMenu(menuBar());
	} else {
		return Result.ok(null);
	}
}

function closeWithoutTab(): (() => void) | null {
	when (macos) {
		return quit;
	} else {
		return null;
	}
}

// The app's one window: closing it ends the app, so what closes it from inside asks the app to quit.
export function desktopWindow(): OwnWindow {
	return {
		guard: (mayClose: () => boolean): void => {
			onWindowEvent((label: string, eventType: int32): void => {
				if (eventType == WindowEventCloseRequested && !mayClose()) { preventClose(); }
			});
			onExitRequested((): void => { if (!mayClose()) { preventExit(); } });
		},
		ask: (question: CloseQuestion): Result<int32, string> => {
			const pressed = messageBox(question.title, question.message, question.buttons, MessageStyle.Warning);
			if (!pressed.ok) { console.log(`medic: ${pressed.error}`); }
			return pressed;
		},
		closeWithoutTab: closeWithoutTab(),
		setTitle: setWindowTitle,
	};
}
